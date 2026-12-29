# =============================================
# Classes/ForgeConstraint.ps1
# =============================================
# Ограничения версий: ^1.5.0, ~1.0, 1.5, 1.1.1.1, ^1.2-beta, *, latest
class ForgeConstraint {
    # Разрешить prerelease для любых ограничений
    static [bool]$AllowPrerelease = $false

    static [ForgeVersion]ParseTag([string]$tag) {
        return [ForgeVersion]::Parse($tag)
    }

    static [bool]IsExact([string]$spec) {
        if ([string]::IsNullOrWhiteSpace($spec)) { return $false }
        $s = $spec.Trim()
        if ($s -eq '*' -or $s -eq 'latest') { return $false }
        if ($s[0] -eq '^' -or $s[0] -eq '~') { return $false }
        return ($null -ne [ForgeVersion]::Parse($s))
    }

    # prerelease внутри диапазона только при суффиксе в самом ограничении
    hidden static [bool]PrereleaseAllowed([ForgeVersion]$ver, [ForgeVersion]$base) {
        if (-not $ver.IsPrerelease) { return $true }
        if ([ForgeConstraint]::AllowPrerelease) { return $true }
        if (-not $base.IsPrerelease) { return $false }
        return ($ver.Major -eq $base.Major -and $ver.Minor -eq $base.Minor -and $ver.Patch -eq $base.Patch)
    }

    # Верхняя граница диапазона, само значение не входит
    hidden static [ForgeVersion]UpperBound([ForgeVersion]$base, [string]$op) {
        if ($op -eq '~') {
            if ($base.Parts -ge 2) { return [ForgeVersion]::FromParts($base.Major, $base.Minor + 1, 0, 0) }
            return [ForgeVersion]::FromParts($base.Major + 1, 0, 0, 0)
        }
        if ($base.Major -gt 0) { return [ForgeVersion]::FromParts($base.Major + 1, 0, 0, 0) }
        if ($base.Parts -eq 1) { return [ForgeVersion]::FromParts(1, 0, 0, 0) }
        if ($base.Minor -gt 0) { return [ForgeVersion]::FromParts(0, $base.Minor + 1, 0, 0) }
        if ($base.Parts -eq 2) { return [ForgeVersion]::FromParts(0, 1, 0, 0) }
        if ($base.Patch -gt 0) { return [ForgeVersion]::FromParts(0, 0, $base.Patch + 1, 0) }
        if ($base.Parts -eq 3) { return [ForgeVersion]::FromParts(0, 0, 1, 0) }
        return [ForgeVersion]::FromParts(0, 0, 0, $base.Revision + 1)
    }

    static [bool]Test([string]$tag, [string]$spec) {
        $ver = [ForgeVersion]::Parse($tag)
        if ($null -eq $ver) { return $false }
        if ([string]::IsNullOrWhiteSpace($spec)) { return $false }
        $s = $spec.Trim()
        if ($s -eq '*' -or $s -eq 'latest') { return $true }
        $op = ''
        if ($s[0] -eq '^' -or $s[0] -eq '~') {
            $op = [string]$s[0]
            $s = $s.Substring(1).Trim()
        }
        $base = [ForgeVersion]::Parse($s)
        if ($null -eq $base) { return $false }
        if (-not [ForgeConstraint]::PrereleaseAllowed($ver, $base)) { return $false }
        $cmp = $ver.CompareTo($base)
        if ($op -eq '') { return ($cmp -eq 0) }
        if ($cmp -lt 0) { return $false }
        $upper = [ForgeConstraint]::UpperBound($base, $op)
        return ($ver.CompareTo($upper) -lt 0)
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
            $v = [ForgeVersion]::Parse($tag)
            if ($null -eq $v) { continue }
            if ($null -eq $bestVer) { $best = $tag; $bestVer = $v; continue }
            $cmp = $v.CompareTo($bestVer)
            if ($cmp -gt 0) { $best = $tag; $bestVer = $v; continue }
            if ($cmp -eq 0) {
                # Равные версии: приоритет у более точной записи тега
                if ($v.Parts -gt $bestVer.Parts) { $best = $tag; $bestVer = $v }
                elseif ($v.Parts -eq $bestVer.Parts -and [string]::CompareOrdinal($tag, $best) -gt 0) { $best = $tag; $bestVer = $v }
            }
        }
        return $best
    }
}