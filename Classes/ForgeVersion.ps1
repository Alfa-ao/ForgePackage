# =============================================
# Classes/ForgeVersion.ps1
# =============================================
# Версия тега: [v]N[.N[.N[.N]]][-суффикс][+метаданные]
class ForgeVersion : System.IComparable {
    [int]$Major
    [int]$Minor
    [int]$Patch
    [int]$Revision
    [int]$Parts
    [string]$CoreText
    [string[]]$Pre
    [string]$Build
    [string]$Raw
    [bool]$IsPrerelease

    static [string]$Pattern = '^[vV]?(?<core>\d{1,9}(?:\.\d{1,9}){0,3})(?:-(?<pre>[0-9A-Za-z\-]+(?:\.[0-9A-Za-z\-]+)*))?(?:\+(?<build>[0-9A-Za-z\-]+(?:\.[0-9A-Za-z\-]+)*))?$'

    ForgeVersion() {
        $this.Pre      = [string[]]@()
        $this.Parts    = 4
        $this.CoreText = '0.0.0.0'
        $this.Raw      = '0.0.0.0'
    }

    static [ForgeVersion]FromParts([int]$major, [int]$minor, [int]$patch, [int]$revision) {
        $v = [ForgeVersion]::new()
        $v.Major    = $major
        $v.Minor    = $minor
        $v.Patch    = $patch
        $v.Revision = $revision
        $v.CoreText = "$major.$minor.$patch.$revision"
        $v.Raw      = $v.CoreText
        return $v
    }

    static [ForgeVersion]Parse([string]$text) {
        if ([string]::IsNullOrWhiteSpace($text)) { return $null }
        $s = $text.Trim()
        $m = [regex]::Match($s, [ForgeVersion]::Pattern)
        if (-not $m.Success) { return $null }
        $v = [ForgeVersion]::new()
        $v.Raw      = $s
        $v.CoreText = $m.Groups['core'].Value
        $nums = @($v.CoreText -split '\.')
        $v.Parts    = $nums.Count
        $v.Major    = [int]($nums[0])
        $v.Minor    = if ($nums.Count -ge 2) { [int]($nums[1]) } else { 0 }
        $v.Patch    = if ($nums.Count -ge 3) { [int]($nums[2]) } else { 0 }
        $v.Revision = if ($nums.Count -ge 4) { [int]($nums[3]) } else { 0 }
        if ($m.Groups['pre'].Success) {
            $v.Pre = [string[]]@($m.Groups['pre'].Value -split '\.')
            $v.IsPrerelease = $true
        }
        if ($m.Groups['build'].Success) { $v.Build = $m.Groups['build'].Value }
        return $v
    }

    # Числовые идентификаторы суффикса ниже текстовых
    hidden static [int]CompareIdentifier([string]$x, [string]$y) {
        $nx = [long]0
        $ny = [long]0
        $xNum = [long]::TryParse($x, [ref]$nx)
        $yNum = [long]::TryParse($y, [ref]$ny)
        if ($xNum -and $yNum) { return $nx.CompareTo($ny) }
        if ($xNum) { return -1 }
        if ($yNum) { return 1 }
        return [string]::CompareOrdinal($x, $y)
    }

    [int]CompareTo([object]$other) {
        if ($null -eq $other) { return 1 }
        $o = $other -as [ForgeVersion]
        if ($null -eq $o) { $o = [ForgeVersion]::Parse([string]$other) }
        if ($null -eq $o) { return 1 }
        $c = $this.Major.CompareTo($o.Major)
        if ($c -ne 0) { return $c }
        $c = $this.Minor.CompareTo($o.Minor)
        if ($c -ne 0) { return $c }
        $c = $this.Patch.CompareTo($o.Patch)
        if ($c -ne 0) { return $c }
        $c = $this.Revision.CompareTo($o.Revision)
        if ($c -ne 0) { return $c }
        if (-not $this.IsPrerelease -and -not $o.IsPrerelease) { return 0 }
        if (-not $this.IsPrerelease) { return 1 }
        if (-not $o.IsPrerelease) { return -1 }
        $a = @($this.Pre)
        $b = @($o.Pre)
        $len = [Math]::Min($a.Count, $b.Count)
        for ($i = 0; $i -lt $len; $i++) {
            $c = [ForgeVersion]::CompareIdentifier($a[$i], $b[$i])
            if ($c -ne 0) { return $c }
        }
        return $a.Count.CompareTo($b.Count)
    }

    [string]ToString() {
        $s = $this.CoreText
        if ($this.IsPrerelease) { $s = $s + '-' + ($this.Pre -join '.') }
        if (-not [string]::IsNullOrEmpty($this.Build)) { $s = $s + '+' + $this.Build }
        return $s
    }

    [string]ToTag() {
        return "v$($this.ToString())"
    }
}