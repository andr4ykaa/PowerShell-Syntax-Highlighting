using System;
using System.Collections.Generic;
using System.IO;
using System.Management.Automation.Language;
using System.Text.RegularExpressions;

namespace Microsoft.PowerShell
{
    public partial class PSConsoleReadLine
    {
        private static volatile HashSet<string> _semanticSnapshotV2;
        private static readonly Regex SemanticNameV2 = new Regex(@"^[\p{L}\p{N}_][\p{L}\p{N}_.-]*$", RegexOptions.CultureInvariant);

        public static int SetSemanticCommandNames(string[] names)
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
            _semanticSnapshotV2 = snapshot;
            return snapshot.Count;
        }

        public static int SemanticCommandCount()
        {
            var snapshot = _semanticSnapshotV2;
            return snapshot == null ? 0 : snapshot.Count;
        }

        public static bool IsSemanticCommandKnown(string name)
        {
            var snapshot = _semanticSnapshotV2;
            return snapshot != null && snapshot.Contains(name);
        }

        private static bool IsUnknownSnapshotCommand(Token token)
        {
            var snapshot = _semanticSnapshotV2;
            string name = token == null ? null : token.Text;
            return snapshot != null && snapshot.Count > 0 && !string.IsNullOrEmpty(name) && SemanticNameV2.IsMatch(name) && !snapshot.Contains(name);
        }
        // A separate immutable metadata snapshot; all prefixes are precomputed outside rendering.
        private static volatile Dictionary<string, HashSet<string>> _semanticParameterNames;
        private HashSet<int> _semanticUnknownParameterOffsets;
        private static readonly Regex SemanticParameterName = new Regex(@"^[A-Za-z][A-Za-z0-9_-]*$", RegexOptions.CultureInvariant);

        public static int SetSemanticParameterNames(string[] entries)
        {
            var snapshot = new Dictionary<string, HashSet<string>>(StringComparer.OrdinalIgnoreCase);
            if (entries != null)
            {
                foreach (string entry in entries)
                {
                    if (entry == null) continue;
                    int separator = entry.IndexOf('|');
                    if (separator <= 0) continue;
                    string command = entry.Substring(0, separator);
                    string name = entry.Substring(separator + 1);
                    if (!SemanticNameV2.IsMatch(command) || !SemanticParameterName.IsMatch(name)) continue;
                    HashSet<string> prefixes;
                    if (!snapshot.TryGetValue(command, out prefixes))
                    {
                        prefixes = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
                        snapshot.Add(command, prefixes);
                    }
                    for (int length = 1; length <= name.Length; length++)
                        prefixes.Add(name.Substring(0, length));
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
                HashSet<string> prefixes;
                if (!snapshot.TryGetValue(name.Value, out prefixes)) continue;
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
                    if (parameter == null || string.IsNullOrEmpty(parameter.ParameterName) || !SemanticParameterName.IsMatch(parameter.ParameterName) || prefixes.Contains(parameter.ParameterName)) continue;
                    if (_semanticUnknownParameterOffsets == null) _semanticUnknownParameterOffsets = new HashSet<int>();
                    _semanticUnknownParameterOffsets.Add(parameter.Extent.StartOffset);
                }
            }
        }

        private bool IsUnknownSnapshotParameter(Token token)
        {
            return token != null && token.Kind == TokenKind.Parameter && _semanticUnknownParameterOffsets != null &&
                _semanticUnknownParameterOffsets.Contains(token.Extent.StartOffset);
        }
    }
}
