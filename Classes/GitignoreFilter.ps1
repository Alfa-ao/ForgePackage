# =============================================
# Classes/GitignoreFilter.ps1
# =============================================
class GitignoreRule {
    [regex]$Regex
    [bool]$Negate
    [bool]$DirOnly
}

class GitignoreFilter {
    [string]$Root
    [System.Collections.Generic.List[GitignoreRule]]$Rules

    GitignoreFilter([string]$root) {
        $this.Root  = $root
        $this.Rules = [System.Collections.Generic.List[GitignoreRule]]::new()
        $file = Join-Path $root ".gitignore"
        if (Test-Path $file) {
            foreach ($line in [System.IO.File]::ReadAllLines($file)) {
                $rule = [GitignoreFilter]::Parse($line)
                if ($null -ne $rule) { $this.Rules.Add($rule) }
            }
        }
    }

    static [GitignoreRule]Parse([string]$line) {
        if ($null -eq $line) { return $null }
        $text = $line.Trim()
        if ($text.Length -eq 0 -or $text.StartsWith('#')) { return $null }

        $rule = [GitignoreRule]::new()
        if ($text.StartsWith('!')) {
            $rule.Negate = $true
            $text = $text.Substring(1)
        }
        if ($text.EndsWith('/')) {
            $rule.DirOnly = $true
            $text = $text.TrimEnd('/')
        }

        $anchored = $text.StartsWith('/') -or $text.Contains('/')
        $text = $text.TrimStart('/')
        if ($text.Length -eq 0) { return $null }

        $pattern = [GitignoreFilter]::ToRegex($text)
        if ($anchored) { $pattern = "^$pattern$" }
        else { $pattern = "(^|/)$pattern$" }

        $rule.Regex = [regex]::new($pattern, [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
        return $rule
    }

    static [string]ToRegex([string]$glob) {
        $sb = [System.Text.StringBuilder]::new()
        $i = 0
        while ($i -lt $glob.Length) {
            $c = $glob[$i]
            if ($c -eq '*') {
                if (($i + 1) -lt $glob.Length -and $glob[$i + 1] -eq '*') {
                    $i += 2
                    if ($i -lt $glob.Length -and $glob[$i] -eq '/') {
                        $i++
                        [void]$sb.Append('(.*/)?')
                    } else {
                        [void]$sb.Append('.*')
                    }
                    continue
                }
                [void]$sb.Append('[^/]*')
            }
            elseif ($c -eq '?') { [void]$sb.Append('[^/]') }
            elseif ($c -eq '[') {
                $end = $glob.IndexOf(']', $i + 1)
                if ($end -gt $i) {
                    $cls = $glob.Substring($i + 1, $end - $i - 1)
                    if ($cls.StartsWith('!')) { $cls = '^' + $cls.Substring(1) }
                    [void]$sb.Append('[' + $cls + ']')
                    $i = $end
                } else {
                    [void]$sb.Append('\[')
                }
            }
            else { [void]$sb.Append([regex]::Escape([string]$c)) }
            $i++
        }
        return $sb.ToString()
    }

    hidden [bool]MatchPath([string]$path, [bool]$isDirectory) {
        $result = $false
        foreach ($rule in $this.Rules) {
            if ($rule.DirOnly -and -not $isDirectory) { continue }
            if ($rule.Regex.IsMatch($path)) { $result = -not $rule.Negate }
        }
        return $result
    }

    # Исключение родительского каталога распространяется на вложенные файлы
    [bool]IsIgnored([string]$relativePath, [bool]$isDirectory) {
        $path = [ForgeSchema]::NormalizePath($relativePath)
        if (-not $path) { return $false }
        $path = $path.Trim('/')
        $segments = $path -split '/'
        for ($i = 1; $i -le $segments.Count; $i++) {
            $sub = ($segments[0..($i - 1)] -join '/')
            $subIsDir = ($i -lt $segments.Count) -or $isDirectory
            if ($this.MatchPath($sub, $subIsDir)) { return $true }
        }
        return $false
    }
}