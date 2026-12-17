# =============================================
# Classes/ForgeSchema.ps1
# =============================================
class ForgeSchema {
    static [string]$Version = "v2"
    static [string]$ScriptSection = "ScriptFileRefs"
    static [string]$StyleSection  = "styleSheets"

    static [string[]]$GroupSections = @('textsGroups', 'texturesGroups', 'widgetGroups', 'soundsGroups')
    static [string[]]$EmptyRemovableSections = @(
        'styleSheets', 'textsGroups', 'texturesGroups', 'widgetGroups', 'soundsGroups'
    )

    static [hashtable]$GroupItemName = @{
        textsGroups    = 'texts'
        texturesGroups = 'textures'
        widgetGroups   = 'widgets'
        soundsGroups   = 'sounds'
    }

    static [string]NormalizePath([string]$path) {
        if ([string]::IsNullOrWhiteSpace($path)) { return $null }
        return $path.Replace('\', '/').Trim()
    }

    # Игровые пути SampleCommon абсолютные, остальные получают префикс пакета
    static [string]FormatPath([string]$path, [string]$prefix) {
        $norm = [ForgeSchema]::NormalizePath($path)
        if ($null -eq $norm) { return $null }
        if ($norm -match '^/?Mods/SampleCommon') {
            if (-not $norm.StartsWith('/')) { $norm = "/$norm" }
            return $norm
        }
        $clean = $norm.TrimStart('/')
        if ([string]::IsNullOrWhiteSpace($prefix)) { return $clean }
        return "$prefix/$clean"
    }

    static [string]GetPrefix([PSCustomObject]$pkg) {
        if (-not $pkg -or -not $pkg.tag) { return "" }
        $parts = $pkg.tag -split '/'
        if ($parts.Count -lt 2) { return "" }
        $dirName = if (-not [string]::IsNullOrWhiteSpace($pkg.name)) { $pkg.name } else { $parts[1] }
        return "Packages/$($parts[0])/$dirName"
    }

    static [bool]HasProp([PSCustomObject]$obj, [string]$name) {
        if ($null -eq $obj) { return $false }
        return ($null -ne $obj.PSObject.Properties[$name])
    }

    # ---------- доступ к свойствам объектов и словарей ----------

    static [bool]HasMember($obj, [string]$name) {
        if ($null -eq $obj) { return $false }
        if ($obj -is [System.Collections.IDictionary]) { return $obj.Contains($name) }
        return ($null -ne $obj.PSObject.Properties[$name])
    }

    static [object]GetMember($obj, [string]$name) {
        if ($null -eq $obj) { return $null }
        if ($obj -is [System.Collections.IDictionary]) { return $obj[$name] }
        if ($null -eq $obj.PSObject.Properties[$name]) { return $null }
        return $obj.$name
    }

    static [void]RemoveMember($obj, [string]$name) {
        if ($null -eq $obj) { return }
        if ($obj -is [System.Collections.IDictionary]) { $obj.Remove($name); return }
        if ($null -ne $obj.PSObject.Properties[$name]) { $obj.PSObject.Properties.Remove($name) }
    }

    static [bool]IsEmptyValue($value) {
        if ($null -eq $value) { return $true }
        if ($value -is [string]) { return [string]::IsNullOrWhiteSpace($value) }
        if ($value -is [System.Collections.IDictionary]) { return ($value.Count -eq 0) }
        if ($value -is [PSCustomObject]) { return (@($value.PSObject.Properties).Count -eq 0) }
        if ($value -is [System.Collections.IEnumerable]) { return (@($value).Count -eq 0) }
        return $false
    }

    # Удаление пустых секций ресурсов и ForgeAddons без downloads
    static [void]PruneEmptySections($forge) {
        if ($null -eq $forge) { return }

        foreach ($section in [ForgeSchema]::EmptyRemovableSections) {
            if (-not [ForgeSchema]::HasMember($forge, $section)) { continue }
            $value = [ForgeSchema]::GetMember($forge, $section)
            if ([ForgeSchema]::IsEmptyValue($value)) {
                [ForgeSchema]::RemoveMember($forge, $section)
            }
        }

        if ([ForgeSchema]::HasMember($forge, 'ForgeAddons')) {
            $node = [ForgeSchema]::GetMember($forge, 'ForgeAddons')
            $downloads = [ForgeSchema]::GetMember($node, 'downloads')
            if ([ForgeSchema]::IsEmptyValue($downloads)) {
                [ForgeSchema]::RemoveMember($forge, 'ForgeAddons')
            }
        }
    }

    # ---------- перечни файлов ----------

    # Полный перечень файлов forge.json всех секций
    static [string[]]CollectFiles([PSCustomObject]$forge) {
        $list = [System.Collections.Generic.List[string]]::new()
        if ($null -eq $forge) { return [string[]]@() }

        if ([ForgeSchema]::HasProp($forge, 'execute') -and $forge.execute -and $forge.execute.unpack) {
            foreach ($item in @($forge.execute.unpack)) {
                $p = [ForgeSchema]::NormalizePath([string]$item)
                if ($p) { $list.Add($p.TrimStart('/')) }
            }
        }

        $scripts = $null
        if ([ForgeSchema]::HasProp($forge, 'ScriptFileRefs')) { $scripts = $forge.ScriptFileRefs }
        elseif ([ForgeSchema]::HasProp($forge, 'files')) { $scripts = $forge.files } # (HELP) files
        if ($scripts) {
            foreach ($prop in $scripts.PSObject.Properties) {
                $p = [ForgeSchema]::NormalizePath($prop.Name)
                if ($p) { $list.Add($p.TrimStart('/')) }
            }
        }

        if ([ForgeSchema]::HasProp($forge, 'styleSheets') -and $forge.styleSheets) {
            foreach ($item in @($forge.styleSheets)) {
                $p = [ForgeSchema]::NormalizePath([string]$item)
                if ($p) { $list.Add($p.TrimStart('/')) }
            }
        }

        foreach ($section in [ForgeSchema]::GroupSections) {
            if (-not [ForgeSchema]::HasProp($forge, $section)) { continue }
            if (-not $forge.$section) { continue }
            foreach ($prop in $forge.$section.PSObject.Properties) {
                $p = [ForgeSchema]::NormalizePath([string]$prop.Value)
                if ($p) { $list.Add($p.TrimStart('/')) }
            }
        }

        return [string[]]@($list | Select-Object -Unique)
    }

    static [bool]ResolveUseCommon([PSCustomObject]$forge, [array]$packages) {
        if ($forge -and $forge.require -and $forge.require.useCommonScripts -eq $true) { return $true }
        foreach ($pkg in @($packages)) {
            if ($pkg -and $pkg.require -and $pkg.require.useCommonScripts -eq $true) { return $true }
        }
        return $false
    }
}