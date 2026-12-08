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
    }
}
