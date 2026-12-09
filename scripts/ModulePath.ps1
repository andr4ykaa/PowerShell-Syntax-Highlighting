# Preserve search precedence. Deduplicate Windows absolute paths case-insensitively
# without resolving paths, touching the registry, or collapsing relative roots.
function Join-PshlModulePath {
    param([string[]]$Roots)
    $seen = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    $paths = [Collections.Generic.List[string]]::new()
    foreach ($root in $Roots) {
        foreach ($part in ([string]$root).Split(';')) {
            if ([string]::IsNullOrWhiteSpace($part)) { continue }
            $key = $part
            $candidate=$part.Trim()
            if ($candidate.Length -ge 2 -and $candidate.StartsWith('"') -and $candidate.EndsWith('"')) { $candidate=$candidate.Substring(1,$candidate.Length-2) }
            if ($candidate -match '^(?:[A-Za-z]:[\\/]|[\\/]{2})') {
                $part=$candidate
                $key = $part.Replace('/','\').TrimEnd('\')
                # A drive root must not collide with drive-relative C:.
                if ($key -match '^[A-Za-z]:$') { $key += '\' }
            }
            if ($seen.Add($key)) { $paths.Add($part) }
        }
    }
    [string]::Join(';',$paths.ToArray())
}
