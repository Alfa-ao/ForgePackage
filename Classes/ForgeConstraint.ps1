# =============================================
# Classes/ForgeConstraint.ps1
# =============================================
# Разбор ограничений версий: ^1.5.0, ~1.0.3, 1.5.0, *
class ForgeConstraint {
    static [version]ParseTag([string]$tag) {
        if ([string]::IsNullOrWhiteSpace($tag)) { return $null }
        $clean = $tag.Trim().TrimStart('v', 'V')
        $parsed = $null
        if ([version]::TryParse($clean, [ref]$parsed)) { return $parsed }
        return $null
    }
    
    static [version]Normalize([version]$v) {
        $minor = if ($v.Minor -lt 0) { 0 } else { $v.Minor }
        $build = if ($v.Build -lt 0) { 0 } else { $v.Build }
        return [version]::new($v.Major, $minor, $build)
    }
    
    static [bool]IsExact([string]$spec) {
        if ([string]::IsNullOrWhiteSpace($spec)) { return $false }
        $s = $spec.Trim()
        if ($s -eq '*' -or $s -eq 'latest') { return $false }
        if ($s[0] -eq '^' -or $s[0] -eq '~') { return $false }
        return ($null -ne [ForgeConstraint]::ParseTag($s))
    }
    
    static [bool]Test([string]$tag, [string]$spec) {
        $ver = [ForgeConstraint]::ParseTag($tag)
        if ($null -eq $ver) { return $false }
        if ([string]::IsNullOrWhiteSpace($spec)) { return $false }
        $s = $spec.Trim()
        if ($s -eq '*' -or $s -eq 'latest') { return $true }
        $op = ''
        if ($s[0] -eq '^' -or $s[0] -eq '~') {
            $op = [string]$s[0]
            $s = $s.Substring(1)
        }
        $baseRaw = [ForgeConstraint]::ParseTag($s)
        if ($null -eq $baseRaw) { return $false }
        $base = [ForgeConstraint]::Normalize($baseRaw)
        $ver3 = [ForgeConstraint]::Normalize($ver)
        if ($ver3 -lt $base) { return $false }
        if ($op -eq '') { return ($ver3 -eq $base) }
        $upper = $null
        if ($op -eq '~') {
            $upper = [version]::new($base.Major, $base.Minor + 1, 0)
        } else {
            if ($base.Major -gt 0) { $upper = [version]::new($base.Major + 1, 0, 0) }
            elseif ($base.Minor -gt 0) { $upper = [version]::new(0, $base.Minor + 1, 0) }
            else { $upper = [version]::new(0, 0, $base.Build + 1) }
        }
        return ($ver3 -lt $upper)
    }
    
    # Максимальный тег под одно ограничение
    static [string]SelectBest([string[]]$tags, [string]$spec) {
        return [ForgeConstraint]::SelectCompatible($tags, [string[]]@($spec))
    }
    
    # Максимальный тег под пересечение ограничений
    static [string]SelectCompatible([string[]]$tags, [string[]]$specs) {
        $best = $null
        $bestVer = $null
        foreach ($tag in @($tags)) {
            $ok = $true
            foreach ($spec in @($specs)) {
                if (-not [ForgeConstraint]::Test($tag, $spec)) { $ok = $false; break }
            }
            if (-not $ok) { continue }
            $v = [ForgeConstraint]::Normalize([ForgeConstraint]::ParseTag($tag))
            if ($null -eq $bestVer -or $v -gt $bestVer) {
                $bestVer = $v
                $best = $tag
            }
        }
        return $best
    }
}