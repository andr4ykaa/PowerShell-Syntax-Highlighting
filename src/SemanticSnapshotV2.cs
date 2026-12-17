using System;
using System.Collections.Generic;
using System.IO;
using System.Reflection;
using System.Management.Automation.Language;
using System.Text.RegularExpressions;

namespace Microsoft.PowerShell
{
    // Process lifetime guard; never called by the renderer. The callback runs on
    // a CLR timer thread, so an idle PowerShell prompt cannot postpone the deadline.
    public sealed class PshlDiscoveryProcessGuard : IDisposable
    {
        private readonly System.Diagnostics.Process _process;
        private readonly System.Threading.Timer _timer;
        private volatile bool _disposed;
        private volatile bool _timeoutTriggered;
        public bool TimeoutTriggered { get { return _timeoutTriggered; } }
        public PshlDiscoveryProcessGuard(System.Diagnostics.Process process, int timeoutMilliseconds)
        {
            if (process == null) throw new ArgumentNullException(nameof(process));
            if (timeoutMilliseconds <= 0) throw new ArgumentOutOfRangeException(nameof(timeoutMilliseconds));
            _process = process;
            _timer = new System.Threading.Timer(OnTimeout, null, timeoutMilliseconds, System.Threading.Timeout.Infinite);
        }
        private void OnTimeout(object ignored)
        {
            if (_disposed) return;
            try
            {
                if (_process.HasExited) return;
                _timeoutTriggered = true;
                _process.Kill();
            }
            // Never propagate an exception out of a timer callback. The owner
            // observes the deadline and retries termination if necessary.
            catch (Exception) { }
        }
        public void Dispose()
        {
            _disposed = true;
            _timer.Dispose();
        }
    }

    // Catalog IPC only; not used by the renderer. BinaryReader is supported on .NET Framework and .NET.
    public sealed class PshlDiscoveryEntry
    {
        public string Name { get; private set; }
        public string ModuleName { get; private set; }
        internal PshlDiscoveryEntry(string name, string moduleName) { Name = name; ModuleName = moduleName; }
    }
    public sealed class PshlDiscoveryResult
    {
        public double ElapsedMs { get; private set; }
        public double NativeMs { get; private set; }
        public double ModuleMs { get; private set; }
        public PshlDiscoveryEntry[] Entries { get; private set; }
        private static double ReadTime(BinaryReader reader)
        {
            double value = reader.ReadDouble();
            if (double.IsNaN(value) || double.IsInfinity(value) || value < 0) throw new InvalidDataException("Invalid discovery timing.");
            return value;
        }
        public static PshlDiscoveryResult Read(string path)
        {
            using (var stream = File.OpenRead(path))
            using (var reader = new BinaryReader(stream, new System.Text.UTF8Encoding(false, true)))
            {
                if (reader.ReadInt32() != 0x4C485350 || reader.ReadInt32() != 1)
                    throw new InvalidDataException("Invalid discovery protocol header.");
                var result = new PshlDiscoveryResult { ElapsedMs = ReadTime(reader), NativeMs = ReadTime(reader), ModuleMs = ReadTime(reader) };
                int count = reader.ReadInt32();
                // Each string uses at least one byte for its length. Reject impossible counts before allocating.
                if (count < 0 || count > (stream.Length - stream.Position) / 2)
                    throw new InvalidDataException("Invalid discovery entry count.");
                var entries = new PshlDiscoveryEntry[count];
                for (int i = 0; i < count; i++)
                {
                    string name = reader.ReadString();
                    string module = reader.ReadString();
                    if (string.IsNullOrEmpty(name)) throw new InvalidDataException("Empty discovery name.");
                    entries[i] = new PshlDiscoveryEntry(name, module);
                }
                if (stream.Position != stream.Length) throw new InvalidDataException("Trailing discovery data.");
                result.Entries = entries;
                return result;
            }
        }
    }

    public partial class PSConsoleReadLine
    {
        private sealed class CommandSnapshot
        {
            public readonly HashSet<string> Names;
            public readonly bool Complete;
            public CommandSnapshot(HashSet<string> names, bool complete) { Names = names; Complete = complete; }
        }
        private static volatile CommandSnapshot _semanticSnapshotV2;
        private static readonly Regex SemanticNameV2 = new Regex(@"^[\p{L}\p{N}_][\p{L}\p{N}_.+-]*$", RegexOptions.CultureInvariant);

        public static int SetSemanticCommandNames(string[] names)
        {
            return SetSemanticNamesCore(names, true);
        }

        public static int SetSemanticPartialCommandNames(string[] names)
        {
            return SetSemanticNamesCore(names, false);
        }

        private static int SetSemanticNamesCore(string[] names, bool complete)
        {
            var snapshot = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            var extensions = new HashSet<string>((Environment.GetEnvironmentVariable("PATHEXT") ?? ".COM;.EXE;.BAT;.CMD").Split(';'), StringComparer.OrdinalIgnoreCase);
            if (names != null)
            {
                foreach (string name in names)
                {
                    if (string.IsNullOrEmpty(name) || !SemanticNameV2.IsMatch(name)) continue;
                    snapshot.Add(name);
                    if (extensions.Contains(Path.GetExtension(name))) snapshot.Add(Path.GetFileNameWithoutExtension(name));
                }
            }
            _semanticSnapshotV2 = new CommandSnapshot(snapshot, complete);
            return snapshot.Count;
        }

        // Disabling profile integration restores syntax-only classification without
        // attempting to unload the process-wide PSReadLine assembly.
        public static void ClearSemanticSnapshots()
        {
            _semanticSnapshotV2 = null;
            _semanticParameterNames = null;
            _semanticScopeAliases = null;
        }

        public static int SemanticCommandCount()
        {
            var snapshot = _semanticSnapshotV2;
            return snapshot == null ? 0 : snapshot.Names.Count;
        }

        public static bool IsSemanticCommandKnown(string name)
        {
            var snapshot = _semanticSnapshotV2;
            return snapshot != null && snapshot.Names.Contains(name);
        }

        private string GetSemanticCommandColor(Token token)
        {
            var snapshot = _semanticSnapshotV2;
            if (snapshot == null) return _options._commandColor;
            string name = token == null ? null : token.Text;
            if (token != null && _semanticUncertainCommandOffsets != null &&
                _semanticUncertainCommandOffsets.Contains(token.Extent.StartOffset))
                return snapshot != null && snapshot.Names.Contains(name) ? _options._commandColor : _options._defaultTokenColor;
            if (snapshot == null || string.IsNullOrEmpty(name) || !SemanticNameV2.IsMatch(name)) return _options._commandColor;
            if (snapshot.Names.Contains(name)) return _options._commandColor;
            if (!snapshot.Complete) return _options._defaultTokenColor;
            return snapshot.Names.Count > 0 ? _options._errorColor : _options._commandColor;
        }
        // Metadata and prefix matches are built off the render path.
        private enum ParameterVerdict { Valid, Unknown, Ambiguous, Uncertain }
        private sealed class PrefixMatch
        {
            private string first, firstFormal;
            private bool multiple, multipleFormal;
            public void Add(string canonical, bool formal)
            {
                if (first == null) first = canonical;
                else if (!StringComparer.OrdinalIgnoreCase.Equals(first, canonical)) multiple = true;
                if (!formal) return;
                if (firstFormal == null) firstFormal = canonical;
                else if (!StringComparer.OrdinalIgnoreCase.Equals(firstFormal, canonical)) multipleFormal = true;
            }
            public bool Ambiguous { get { return multiple && (firstFormal == null || multipleFormal); } }
        }
        private sealed class ParameterMetadata
        {
            public bool Complete = true;
            public readonly HashSet<string> Exact = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            public readonly Dictionary<string, PrefixMatch> Prefixes = new Dictionary<string, PrefixMatch>(StringComparer.OrdinalIgnoreCase);
            public ParameterVerdict Classify(string name)
            {
                // Incomplete metadata cannot prove a miss or an ambiguous prefix.
                if (Exact.Contains(name)) return ParameterVerdict.Valid;
                if (!Complete) return ParameterVerdict.Uncertain;
                PrefixMatch match;
                if (!Prefixes.TryGetValue(name, out match)) return ParameterVerdict.Unknown;
                return match.Ambiguous ? ParameterVerdict.Ambiguous : ParameterVerdict.Valid;
            }
        }
        private static volatile Dictionary<string, ParameterMetadata> _semanticParameterNames;
        private HashSet<int> _semanticUnknownParameterOffsets;
        private HashSet<int> _semanticAmbiguousParameterOffsets;
        private static volatile string _semanticAmbiguousColor = "\u001b[93m";
        private static readonly Regex SemanticParameterName = new Regex(@"^[A-Za-z][A-Za-z0-9_-]*$", RegexOptions.CultureInvariant);

        // A process-local identity for immutable function ASTs, not a source hash.
        // Weak keys avoid retaining removed/redefined functions or their source.
        // A different AST conservatively invalidates even identical source text.
        private sealed class FunctionDefinitionIdentity
        {
            public readonly string Id;
            public FunctionDefinitionIdentity(long id) { Id = id.ToString(System.Globalization.CultureInfo.InvariantCulture); }
        }
        private static long _semanticNextFunctionDefinitionId;
        private static readonly System.Runtime.CompilerServices.ConditionalWeakTable<Ast, FunctionDefinitionIdentity>
            SemanticFunctionDefinitionIds = new System.Runtime.CompilerServices.ConditionalWeakTable<Ast, FunctionDefinitionIdentity>();
        private static FunctionDefinitionIdentity NewSemanticFunctionDefinitionId(Ast ast)
        {
            return new FunctionDefinitionIdentity(System.Threading.Interlocked.Increment(ref _semanticNextFunctionDefinitionId));
        }
        private static readonly System.Runtime.CompilerServices.ConditionalWeakTable<Ast, FunctionDefinitionIdentity>.CreateValueCallback
            SemanticFunctionDefinitionIdFactory = NewSemanticFunctionDefinitionId;
        public static string GetSemanticFunctionDefinitionId(Ast ast)
        {
            if (ast == null) return string.Empty;
            if (ast.Parent is FunctionDefinitionAst) ast = ast.Parent;
            return SemanticFunctionDefinitionIds.GetValue(ast, SemanticFunctionDefinitionIdFactory).Id;
        }

        // Called only during metadata refresh, never from Render/GetTokenColor.
        // CustomAttributeData reads declarations without invoking constructors,
        // property getters or IDynamicParameters.GetDynamicParameters().
        public static string[] GetSemanticReflectedParameterRows(Type type)
        {
            var rows = new List<string>();
            if (type == null) return rows.ToArray();
            const BindingFlags flags = BindingFlags.Public | BindingFlags.Instance;
            foreach (var property in type.GetProperties(flags)) AddReflectedParameterRows(property, rows);
            foreach (var field in type.GetFields(flags)) AddReflectedParameterRows(field, rows);
            return rows.ToArray();
        }

        private static void AddReflectedParameterRows(MemberInfo member, List<string> rows)
        {
            if (!SemanticParameterName.IsMatch(member.Name)) return;
            var attributes = member.GetCustomAttributesData();
            bool parameter = false;
            foreach (var attribute in attributes)
                if (attribute.AttributeType == typeof(System.Management.Automation.ParameterAttribute)) { parameter = true; break; }
            if (!parameter) return;
            rows.Add(member.Name + "|" + member.Name + "|formal");
            foreach (var attribute in attributes)
            {
                if (attribute.AttributeType != typeof(System.Management.Automation.AliasAttribute)) continue;
                foreach (var argument in attribute.ConstructorArguments)
                {
                    var aliases = argument.Value as IList<CustomAttributeTypedArgument>;
                    if (aliases == null) continue;
                    foreach (var alias in aliases)
                    {
                        string name = alias.Value as string;
                        if (name != null && SemanticParameterName.IsMatch(name))
                            rows.Add(name + "|" + member.Name + "|formal");
                    }
                }
            }
        }

        public static void SetSemanticAmbiguousColor(ConsoleColor color)
        {
            int value = (int)color;
            if (value < 0 || value > 15) throw new ArgumentOutOfRangeException(nameof(color));
            // ConsoleColor uses BGR bits; ANSI SGR uses RGB ordering.
            int ansi = ((value & 1) << 2) | (value & 2) | ((value & 4) >> 2);
            _semanticAmbiguousColor = "\u001b[" + ((value < 8 ? 30 : 90) + ansi) + "m";
        }

        // Rows: command|spelling|canonical|formal/common. Legacy two-field rows
        // remain supported for the existing API and regression fixtures.
        // command|!partial marks an incomplete record; it dominates any rows.
        public static int SetSemanticParameterNames(string[] entries)
        {
            var snapshot = new Dictionary<string, ParameterMetadata>(StringComparer.OrdinalIgnoreCase);
            if (entries != null)
            {
                // Read completeness first: partial commands do not need prefix
                // tables, and a late marker must not change earlier verdicts.
                foreach (string entry in entries)
                {
                    const string marker = "|!partial";
                    if (entry == null || !entry.EndsWith(marker, StringComparison.Ordinal)) continue;
                    string command = entry.Substring(0, entry.Length - marker.Length);
                    if (!SemanticNameV2.IsMatch(command)) continue;
                    snapshot[command] = new ParameterMetadata { Complete = false };
                }
                foreach (string entry in entries)
                {
                    if (entry == null || entry.EndsWith("|!partial", StringComparison.Ordinal)) continue;
                    string[] parts = entry.Split('|');
                    if (parts.Length != 2 && parts.Length != 4) continue;
                    string command = parts[0], name = parts[1];
                    string canonical = parts.Length == 2 ? name : parts[2];
                    bool formal = parts.Length == 2 || parts[3] == "formal";
                    if (parts.Length == 4 && !formal && parts[3] != "common") continue;
                    if (!SemanticNameV2.IsMatch(command) || !SemanticParameterName.IsMatch(name) || !SemanticParameterName.IsMatch(canonical)) continue;
                    ParameterMetadata metadata;
                    if (!snapshot.TryGetValue(command, out metadata))
                    {
                        metadata = new ParameterMetadata();
                        snapshot.Add(command, metadata);
                    }
                    metadata.Exact.Add(name);
                    if (!metadata.Complete) continue;
                    for (int length = 1; length <= name.Length; length++)
                    {
                        string prefix = name.Substring(0, length);
                        PrefixMatch match;
                        if (!metadata.Prefixes.TryGetValue(prefix, out match))
                        {
                            match = new PrefixMatch();
                            metadata.Prefixes.Add(prefix, match);
                        }
                        match.Add(canonical, formal);
                    }
                }
            }
            _semanticParameterNames = snapshot;
            return snapshot.Count;
        }

        public static int SemanticParameterCommandCount()
        {
            var snapshot = _semanticParameterNames;
            return snapshot == null ? 0 : snapshot.Count;
        }

        public static int SemanticPartialParameterCommandCount()
        {
            var snapshot = _semanticParameterNames;
            int count = 0;
            if (snapshot != null)
                foreach (var metadata in snapshot.Values)
                    if (!metadata.Complete) count++;
            return count;
        }

        // A separate immutable resolution map covers aliases and function/filter
        // names even when parameter metadata is unavailable. Empty targets mark
        // potentially arbitrary code or ambiguous resolution.
        private static volatile Dictionary<string, string> _semanticScopeAliases;
        private HashSet<int> _semanticUncertainCommandOffsets;
        private static readonly HashSet<string> ScopeMutators = new HashSet<string>(StringComparer.OrdinalIgnoreCase)
        {
            "Set-Alias", "New-Alias", "Remove-Alias", "Import-Alias", "sal", "nal", "ipal",
            "Import-Module", "Remove-Module", "New-Module", "Export-ModuleMember", "ipmo", "rmo", "nmo",
            "Invoke-Expression", "iex", "Invoke-Command", "icm", "Get-Command", "gcm",
            "Set-Item", "New-Item", "Remove-Item", "Rename-Item", "Copy-Item", "Move-Item", "Clear-Item",
            "si", "ni", "ri", "rm", "del", "erase", "rd", "rmdir", "ren", "rni", "mv", "mi", "cp", "cpi", "copy", "cli",
            "Set-Variable", "New-Variable", "Remove-Variable", "Clear-Variable", "sv", "nv", "rv", "clv",
            "Set-Location", "Push-Location", "Pop-Location", "cd", "chdir", "sl", "pushd", "popd",
            "New-PSDrive", "Remove-PSDrive", "Enter-PSSession", "Exit-PSSession", "Import-PSSession",
            "Set-PSBreakpoint", "Enter-PSHostProcess", "Exit-PSHostProcess", "Invoke-Item", "ii"
        };

        public static void SetSemanticScopeInventory(string[] entries)
        {
            var aliases = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
            if (entries != null)
            {
                foreach (string entry in entries)
                {
                    if (entry == null) continue;
                    int separator = entry.IndexOf('|');
                    if (separator <= 0) continue;
                    string name = entry.Substring(0, separator);
                    if (!SemanticNameV2.IsMatch(name)) continue;
                    // A duplicate or missing target is uncertain, not a resolution.
                    aliases[name] = aliases.ContainsKey(name) ? null : entry.Substring(separator + 1);
                }
            }
            _semanticScopeAliases = aliases;
        }

        // Provider context is captured at prompt time, never by the renderer.
        private static volatile bool _semanticFileSystemContext;
        private static volatile bool _semanticAbsoluteSearchRoots;
        public static void SetSemanticScopeContext(bool fileSystem, bool absoluteSearchRoots)
        {
            _semanticFileSystemContext = fileSystem;
            _semanticAbsoluteSearchRoots = absoluteSearchRoots;
        }

        private static readonly HashSet<string> FileOperations = new HashSet<string>(StringComparer.OrdinalIgnoreCase)
        {
            "Set-Item", "New-Item", "Remove-Item", "Rename-Item", "Copy-Item", "Move-Item", "Clear-Item",
            "Set-Location", "Push-Location", "mkdir"
        };
        private static readonly HashSet<string> LiteralPathParameters = new HashSet<string>(StringComparer.OrdinalIgnoreCase)
        { "Path", "LiteralPath", "Destination", "NewName", "Name", "ItemType" };
        private static readonly HashSet<string> FileSwitches = new HashSet<string>(StringComparer.OrdinalIgnoreCase)
        { "Force", "Recurse", "PassThru", "WhatIf", "Confirm", "Verbose", "Debug" };

        // Deliberately small grammar: common literal filesystem paths and explicit
        // full parameter names only. No provider-qualified, dynamic, splatted,
        // pipeline-fed or drive-relative operands. This is not a parameter binder.
        private static bool IsLiteralFileOperation(CommandAst command, string operation)
        {
            if (!_semanticFileSystemContext || !_semanticAbsoluteSearchRoots) return false;
            if (!FileOperations.Contains(operation)) return false;
            // Avoid pipeline input changing the effective path/provider.
            var pipeline = command.Parent as PipelineAst;
            if (pipeline == null || pipeline.PipelineElements.Count != 1 || command.Redirections.Count != 0) return false;
            int operands = 0;
            bool needsValue = false;
            for (int i = 1; i < command.CommandElements.Count; i++)
            {
                var item = command.CommandElements[i];
                var parameter = item as CommandParameterAst;
                if (parameter != null)
                {
                    if (needsValue || parameter.Argument != null) return false;
                    if (FileSwitches.Contains(parameter.ParameterName)) continue;
                    if (!LiteralPathParameters.Contains(parameter.ParameterName)) return false;
                    needsValue = true;
                    continue;
                }
                var literal = item as StringConstantExpressionAst;
                if (literal == null || string.IsNullOrEmpty(literal.Value) || literal.Value.IndexOf(':') >= 0 ||
                    literal.Value.StartsWith("-", StringComparison.Ordinal)) return false;
                operands++;
                needsValue = false;
            }
            return !needsValue && operands > 0;
        }

        private static bool MayChangeResolution(CommandAst command, Dictionary<string, string> aliases)
        {
            if (command.InvocationOperator != TokenKind.Unknown || command.CommandElements.Count == 0) return true;
            string name = command.GetCommandName();
            if (string.IsNullOrEmpty(name)) return true;
            // Follow actual aliases before classifying a leaf. Trusted filesystem
            // operations are explicitly marked by the imported-command inventory.
            for (int depth = 0; depth < 32; depth++)
            {
                string target;
                if (aliases != null && aliases.TryGetValue(name, out target))
                {
                    if (string.IsNullOrEmpty(target)) return true;
                    if (target.StartsWith("@file:", StringComparison.Ordinal))
                        return !IsLiteralFileOperation(command, target.Substring(6));
                    name = target;
                    continue;
                }
                int qualifier = name.LastIndexOf('\\');
                string leaf = qualifier < 0 ? name : name.Substring(qualifier + 1);
                if (ScopeMutators.Contains(leaf) || FileOperations.Contains(leaf)) return true;
                return !SemanticNameV2.IsMatch(name) || name.EndsWith(".ps1", StringComparison.OrdinalIgnoreCase);
            }
            return true; // cycle or excessive alias depth
        }

        private static bool IsDeferredNode(Ast node, ScriptBlockAst root)
        {
            for (Ast parent = node.Parent; parent != null; parent = parent.Parent)
            {
                if (parent is ScriptBlockAst) return !ReferenceEquals(parent, root);
            }
            return true;
        }

        // A literal block stored in a variable is not executed. A block supplied
        // directly to a command may execute now (ForEach-Object, Where-Object, etc.).
        // Preserve the barrier for explicit scope mutations in those callbacks,
        // without using their parameter metadata or treating all method calls as mutations.
        private static bool IsPotentialCallback(Ast node, ScriptBlockAst root)
        {
            bool callback = false;
            for (Ast parent = node.Parent; parent != null; parent = parent.Parent)
            {
                var block = parent as ScriptBlockAst;
                if (block == null) continue;
                if (ReferenceEquals(block, root)) return callback;
                var expression = block.Parent as ScriptBlockExpressionAst;
                if (expression == null || !(expression.Parent is CommandAst || expression.Parent is CommandParameterAst)) return false;
                callback = true;
            }
            return false;
        }

        // One narrow UX exception: a no-argument ToString() on the output of a
        // bare, parameterless Get-Date with current static metadata. Do not treat
        // arbitrary member calls, receivers or shadowed Get-Date as pure.
        private static bool IsDateToString(InvokeMemberExpressionAst member,
            Dictionary<string, ParameterMetadata> metadata, Dictionary<string, string> aliases)
        {
            if (member.Static || (member.Arguments != null && member.Arguments.Count != 0) || metadata == null || !metadata.ContainsKey("Get-Date") || !metadata["Get-Date"].Complete ||
                (aliases != null && aliases.ContainsKey("Get-Date"))) return false;
            var method = member.Member as StringConstantExpressionAst;
            var receiver = member.Expression as ParenExpressionAst;
            var pipeline = receiver == null ? null : receiver.Pipeline as PipelineAst;
            if (method == null || !method.Value.Equals("ToString", StringComparison.OrdinalIgnoreCase) ||
                pipeline == null || pipeline.PipelineElements.Count != 1) return false;
            var command = pipeline.PipelineElements[0] as CommandAst;
            return command != null && command.InvocationOperator == TokenKind.Unknown && command.CommandElements.Count == 1 &&
                command.Redirections.Count == 0 && string.Equals(command.GetCommandName(), "Get-Date", StringComparison.OrdinalIgnoreCase);
        }

        private static bool IsCallbackToString(InvokeMemberExpressionAst member)
        {
            var method = member.Member as StringConstantExpressionAst;
            var receiver = member.Expression as VariableExpressionAst;
            return !member.Static && (member.Arguments == null || member.Arguments.Count == 0) &&
                method != null && method.Value.Equals("ToString", StringComparison.OrdinalIgnoreCase) &&
                receiver != null && (receiver.VariablePath.UserPath == "_" ||
                    receiver.VariablePath.UserPath.Equals("PSItem", StringComparison.OrdinalIgnoreCase));
        }

        private static bool IsResolutionVariable(VariableExpressionAst variable)
        {
            string path = variable.VariablePath.UserPath;
            int colon = path.IndexOf(':');
            if (colon < 0) return false;
            string drive = path.Substring(0, colon);
            // Reads of $env:... are common and do not mutate the provider.
            bool written = false;
            for (Ast node = variable.Parent; node != null; node = node.Parent)
            {
                var assignment = node as AssignmentStatementAst;
                if (assignment != null && variable.Extent.StartOffset >= assignment.Left.Extent.StartOffset &&
                    variable.Extent.EndOffset <= assignment.Left.Extent.EndOffset) { written = true; break; }
                if (node is UnaryExpressionAst) { written = true; break; }
            }
            if (!written) return false;
            // Ordinary scoped variables do not directly modify command providers.
            return !drive.Equals("global", StringComparison.OrdinalIgnoreCase) &&
                !drive.Equals("local", StringComparison.OrdinalIgnoreCase) &&
                !drive.Equals("script", StringComparison.OrdinalIgnoreCase) &&
                !drive.Equals("private", StringComparison.OrdinalIgnoreCase) &&
                !drive.Equals("using", StringComparison.OrdinalIgnoreCase);
        }

        // Walk the existing AST, not the input text. Statement blocks, pipelines,
        // assignments, and subexpressions share the current execution context.
        // Deferred script blocks may run later/in another runspace; do not assume
        // their command resolution matches the interactive snapshot. Explicit
        // scope mutations poison the entire input (including loops/branches and
        // possible alias-to-function shadowing), not just text after the mutation.
        // This is a conservative syntactic guard, not a dataflow interpreter.
        private void UpdateSemanticParameterOffsets(Ast rootAst)
        {
            _semanticUnknownParameterOffsets = null;
            _semanticAmbiguousParameterOffsets = null;
            _semanticUncertainCommandOffsets = null;
            var root = rootAst as ScriptBlockAst;
            if (root == null) return;
            var snapshot = _semanticParameterNames;
            var aliases = _semanticScopeAliases;
            bool uncertain = root.ParamBlock != null || root.DynamicParamBlock != null ||
                root.BeginBlock != null || root.ProcessBlock != null;
            bool resolutionEffect = false;
            int immediateCommands = 0;
            CommandAst onlyImmediate = null;
            var commands = new List<CommandAst>();
            foreach (Ast node in root.FindAll(n => n is CommandAst || n is FunctionDefinitionAst ||
                n is TypeDefinitionAst || n is UsingStatementAst || n is InvokeMemberExpressionAst ||
                n is VariableExpressionAst || n is ErrorStatementAst || n is ErrorExpressionAst, true))
            {
                var command = node as CommandAst;
                bool deferred = IsDeferredNode(node, root);
                if (command != null)
                {
                    commands.Add(command);
                    if (!deferred) { immediateCommands++; onlyImmediate = command; }
                    if ((!deferred || IsPotentialCallback(node, root)) && MayChangeResolution(command, aliases)) resolutionEffect = true;
                }
                else
                {
                    if (deferred && !IsPotentialCallback(node, root)) continue;
                    var variable = node as VariableExpressionAst;
                    var member = node as InvokeMemberExpressionAst;
                    if (member != null)
                    {
                        if (!IsDateToString(member, snapshot, aliases) && !(deferred && IsCallbackToString(member))) uncertain = true;
                        // The ToString exceptions are UX heuristics; arbitrary
                        // member calls and explicit callback mutations still guard.
                    }
                    else if (variable == null || IsResolutionVariable(variable)) uncertain = true;
                }
            }
            // A standalone static mutator is resolved before its own effect.
            // In a compound input, ordering (especially across loops) is not
            // assumed; even a later mutator can affect an earlier iteration.
            bool standalone = immediateCommands == 1 && commands.Count == 1 && root.EndBlock != null &&
                root.EndBlock.Statements.Count == 1 && root.EndBlock.Statements[0] is PipelineAst &&
                ReferenceEquals(onlyImmediate.Parent, root.EndBlock.Statements[0]);
            uncertain = uncertain || (resolutionEffect && !standalone);
            foreach (var command in commands)
            {
                if (uncertain || IsDeferredNode(command, root) || command.InvocationOperator != TokenKind.Unknown)
                {
                    if (command.CommandElements.Count > 0)
                    {
                        if (_semanticUncertainCommandOffsets == null) _semanticUncertainCommandOffsets = new HashSet<int>();
                        _semanticUncertainCommandOffsets.Add(command.CommandElements[0].Extent.StartOffset);
                    }
                    continue;
                }
                if (snapshot == null || snapshot.Count == 0 || command.InvocationOperator != TokenKind.Unknown || command.CommandElements.Count == 0) continue;
                var name = command.CommandElements[0] as StringConstantExpressionAst;
                if (name == null || name.StringConstantType != StringConstantType.BareWord) continue;
                ParameterMetadata metadata;
                if (!snapshot.TryGetValue(name.Value, out metadata)) continue;
                // Stop-parsing/end-of-parameters and splatting are left to PowerShell.
                bool skip = false;
                foreach (var item in command.CommandElements)
                {
                    var variable = item as VariableExpressionAst;
                    if ((variable != null && variable.Splatted) || item.Extent.Text == "--" || item.Extent.Text.StartsWith("--%", StringComparison.Ordinal)) { skip = true; break; }
                }
                if (skip) continue;
                foreach (var item in command.CommandElements)
                {
                    var parameter = item as CommandParameterAst;
                    if (parameter == null || string.IsNullOrEmpty(parameter.ParameterName) || !SemanticParameterName.IsMatch(parameter.ParameterName)) continue;
                    var verdict = metadata.Classify(parameter.ParameterName);
                    if (verdict == ParameterVerdict.Unknown)
                    {
                        if (_semanticUnknownParameterOffsets == null) _semanticUnknownParameterOffsets = new HashSet<int>();
                        _semanticUnknownParameterOffsets.Add(parameter.Extent.StartOffset);
                    }
                    else if (verdict == ParameterVerdict.Ambiguous)
                    {
                        if (_semanticAmbiguousParameterOffsets == null) _semanticAmbiguousParameterOffsets = new HashSet<int>();
                        _semanticAmbiguousParameterOffsets.Add(parameter.Extent.StartOffset);
                    }
                }
            }
        }

        private bool IsUnknownSnapshotParameter(Token token)
        {
            return token != null && token.Kind == TokenKind.Parameter && _semanticUnknownParameterOffsets != null &&
                _semanticUnknownParameterOffsets.Contains(token.Extent.StartOffset);
        }
        private string GetSemanticParameterColor(Token token)
        {
            if (_semanticParameterNames == null) return _options._parameterColor;
            if (IsUnknownSnapshotParameter(token)) return _options._errorColor;
            if (token != null && token.Kind == TokenKind.Parameter && _semanticAmbiguousParameterOffsets != null &&
                _semanticAmbiguousParameterOffsets.Contains(token.Extent.StartOffset)) return _semanticAmbiguousColor;
            return _options._parameterColor;
        }
    }
}
