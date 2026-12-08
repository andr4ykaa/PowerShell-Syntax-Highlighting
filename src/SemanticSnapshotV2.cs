using System;
using System.Collections.Generic;
using System.IO;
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
        private static readonly Regex SemanticNameV2 = new Regex(@"^[\p{L}\p{N}_][\p{L}\p{N}_.-]*$", RegexOptions.CultureInvariant);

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
            string name = token == null ? null : token.Text;
            if (snapshot == null || string.IsNullOrEmpty(name) || !SemanticNameV2.IsMatch(name)) return _options._commandColor;
            if (snapshot.Names.Contains(name)) return _options._commandColor;
            if (!snapshot.Complete) return _options._defaultTokenColor;
            return snapshot.Names.Count > 0 ? _options._errorColor : _options._commandColor;
        }
        // Metadata and prefix matches are built off the render path.
        private enum ParameterVerdict { Valid, Unknown, Ambiguous }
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
            public readonly HashSet<string> Exact = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            public readonly Dictionary<string, PrefixMatch> Prefixes = new Dictionary<string, PrefixMatch>(StringComparer.OrdinalIgnoreCase);
            public ParameterVerdict Classify(string name)
            {
                if (Exact.Contains(name)) return ParameterVerdict.Valid;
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
        public static int SetSemanticParameterNames(string[] entries)
        {
            var snapshot = new Dictionary<string, ParameterMetadata>(StringComparer.OrdinalIgnoreCase);
            if (entries != null)
            {
                foreach (string entry in entries)
                {
                    if (entry == null) continue;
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

        // The existing parser already supplies the AST. Do not parse again, resolve
        // commands, invoke PowerShell, or access the filesystem in the renderer.
        private void UpdateSemanticParameterOffsets(Ast rootAst)
        {
            var ast = rootAst as ScriptBlockAst;
            _semanticUnknownParameterOffsets = null;
            _semanticAmbiguousParameterOffsets = null;
            var snapshot = _semanticParameterNames;
            if (snapshot == null || snapshot.Count == 0 || ast == null || ast.ParamBlock != null ||
                ast.DynamicParamBlock != null || ast.BeginBlock != null || ast.ProcessBlock != null ||
                ast.EndBlock == null || ast.EndBlock.Statements.Count != 1) return;
            var pipeline = ast.EndBlock.Statements[0] as PipelineAst;
            if (pipeline == null) return;
            foreach (var element in pipeline.PipelineElements)
            {
                var command = element as CommandAst;
                if (command == null || command.InvocationOperator != TokenKind.Unknown || command.CommandElements.Count == 0) continue;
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
            if (IsUnknownSnapshotParameter(token)) return _options._errorColor;
            if (token != null && token.Kind == TokenKind.Parameter && _semanticAmbiguousParameterOffsets != null &&
                _semanticAmbiguousParameterOffsets.Contains(token.Extent.StartOffset)) return _semanticAmbiguousColor;
            return _options._parameterColor;
        }
    }
}
