# =============================================
# Classes/XdbManager.ps1
# =============================================
class XdbManager {
    [string]$FilePath
    [xml]$XmlDoc

    XdbManager([string]$path) {
        $this.FilePath = $path
    }

    [void]Load() {
        if (Test-Path $this.FilePath) {
            $this.XmlDoc = [xml](Get-Content $this.FilePath -Encoding UTF8)
        } else {
            throw "Файл XDB не найден: $($this.FilePath)"
        }
    }

    [void]Save() {
        $settings = New-Object System.Xml.XmlWriterSettings
        $settings.Indent = $true
        $settings.IndentChars = (" " * 4)
        $settings.Encoding = New-Object System.Text.UTF8Encoding $false
        $settings.OmitXmlDeclaration = $false
        $writer = [System.Xml.XmlWriter]::Create($this.FilePath, $settings)
        $this.XmlDoc.Save($writer)
        $writer.Close()
    }

    # ---------- чтение секций ----------

    static [string[]]ReadHrefList([xml]$doc, [string]$section) {
        $result = [System.Collections.Generic.List[string]]::new()
        if ($null -eq $doc) { return [string[]]@() }
        $node = $doc.SelectSingleNode("/UIAddon/$section")
        if ($node) {
            foreach ($item in $node.SelectNodes("Item")) {
                $href = $item.GetAttribute("href")
                if (-not [string]::IsNullOrWhiteSpace($href)) { $result.Add($href.Replace('\', '/')) }
            }
        }
        return [string[]]$result.ToArray()
    }

    static [System.Collections.Specialized.OrderedDictionary]ReadGroups([xml]$doc, [string]$section, [string]$itemName) {
        $map = [System.Collections.Specialized.OrderedDictionary]::new()
        if ($null -eq $doc) { return $map }
        $node = $doc.SelectSingleNode("/UIAddon/$section")
        if ($node) {
            foreach ($item in $node.SelectNodes("Item")) {
                $nameNode = $item.SelectSingleNode("groupName")
                $refNode  = $item.SelectSingleNode($itemName)
                if ($nameNode -and $refNode) {
                    $key  = $nameNode.InnerText.Trim()
                    $href = $refNode.GetAttribute("href")
                    if ($key -and $href) { $map[$key] = $href.Replace('\', '/') }
                }
            }
        }
        return $map
    }

    # ---------- служебные ----------

    hidden [System.Xml.XmlElement]EnsureNode([string]$name) {
        $node = $this.XmlDoc.SelectSingleNode("/UIAddon/$name")
        if (-not $node) {
            $node = $this.XmlDoc.CreateElement($name)
            $this.XmlDoc.UIAddon.AppendChild($node) | Out-Null
        }
        return $node
    }

    hidden [void]SetChildText([System.Xml.XmlElement]$parent, [string]$name, [string]$value) {
        $node = $parent.SelectSingleNode($name)
        if (-not $node) {
            $node = $this.XmlDoc.CreateElement($name)
            $parent.AppendChild($node) | Out-Null
        }
        $node.InnerText = $value
    }

        hidden [void]RemoveSection([string]$section) {
        $node = $this.XmlDoc.SelectSingleNode("/UIAddon/$section")
        if ($node) {
            $node.ParentNode.RemoveChild($node) | Out-Null
            Write-Host "  -> Remove $section (empty)" -ForegroundColor DarkGray
        }
    }

    hidden [void]WriteHrefList([string]$section, [System.Collections.Generic.List[string]]$items) {
        $paths = [System.Collections.Generic.List[string]]::new()
        foreach ($path in @($items)) {
            if (-not [string]::IsNullOrWhiteSpace($path)) { $paths.Add($path) }
        }

        $node = $this.XmlDoc.SelectSingleNode("/UIAddon/$section")

        if ($paths.Count -eq 0) {
            if ($section -in [ForgeSchema]::EmptyRemovableSections) {
                $this.RemoveSection($section)
            } elseif ($node) {
                $node.RemoveAll()
                Write-Host "  -> Update $section (0)" -ForegroundColor DarkGray
            }
            return
        }

        if (-not $node) { $node = $this.EnsureNode($section) }
        $node.RemoveAll()
        Write-Host "  -> Update $section ($($paths.Count))" -ForegroundColor DarkGray
        foreach ($path in $paths) {
            $item = $this.XmlDoc.CreateElement("Item")
            $item.SetAttribute("href", $path)
            $node.AppendChild($item) | Out-Null
        }
    }

    hidden [void]WriteGroups([string]$section, [string]$itemName, [System.Collections.Specialized.OrderedDictionary]$groups) {
        $valid = [System.Collections.Specialized.OrderedDictionary]::new()
        if ($null -ne $groups) {
            foreach ($key in $groups.Keys) {
                $name = [string]$key
                $href = [string]$groups[$key]
                if ([string]::IsNullOrWhiteSpace($name) -or [string]::IsNullOrWhiteSpace($href)) { continue }
                $valid[$name] = $href
            }
        }

        if ($valid.Count -eq 0) {
            $this.RemoveSection($section)
            return
        }

        $node = $this.EnsureNode($section)
        $node.RemoveAll()
        Write-Host "  -> Update $section ($($valid.Count))" -ForegroundColor DarkGray
        foreach ($key in $valid.Keys) {
            $item = $this.XmlDoc.CreateElement("Item")
            $nameNode = $this.XmlDoc.CreateElement("groupName")
            $nameNode.InnerText = [string]$key
            $item.AppendChild($nameNode) | Out-Null
            $refNode = $this.XmlDoc.CreateElement($itemName)
            $refNode.SetAttribute("href", [string]$valid[$key])
            $item.AppendChild($refNode) | Out-Null
            $node.AppendChild($item) | Out-Null
        }
    }

    # ---------- накопление данных ----------

    hidden [void]CollectScripts([System.Collections.Specialized.OrderedDictionary]$target, [PSCustomObject]$source, [string]$prefix) {
        if ($null -eq $source) { return }
        $node = $null
        if ([ForgeSchema]::HasProp($source, 'ScriptFileRefs')) { $node = $source.ScriptFileRefs }
        elseif ([ForgeSchema]::HasProp($source, 'files')) { $node = $source.files }
        if ($null -eq $node) { return }

        foreach ($prop in $node.PSObject.Properties) {
            $path = [ForgeSchema]::FormatPath($prop.Name, $prefix)
            if ([string]::IsNullOrWhiteSpace($path)) { continue }
            $priority = 10.0
            $parsed = 0.0
            if ([double]::TryParse([string]$prop.Value, [System.Globalization.NumberStyles]::Float, [System.Globalization.CultureInfo]::InvariantCulture, [ref]$parsed)) {
                $priority = $parsed
            }
            # Жесткие приоритеты CoreScripts важнее значений из forge.json
            if ([ForgeContext]::CommonScriptsPriority.ContainsKey($path)) {
                $priority = [ForgeContext]::CommonScriptsPriority[$path]
            }
            $target[$path] = $priority
        }
    }

    hidden [void]CollectStyles([System.Collections.Generic.List[string]]$target, [PSCustomObject]$source, [string]$prefix) {
        if (-not [ForgeSchema]::HasProp($source, 'styleSheets')) { return }
        if (-not $source.styleSheets) { return }
        foreach ($item in @($source.styleSheets)) {
            $path = [ForgeSchema]::FormatPath([string]$item, $prefix)
            if ([string]::IsNullOrWhiteSpace($path)) { continue }
            if (-not $target.Contains($path)) { $target.Add($path) }
        }
    }

    hidden [void]CollectGroups([hashtable]$target, [PSCustomObject]$source, [string]$prefix) {
        if ($null -eq $source) { return }
        foreach ($section in [ForgeSchema]::GroupSections) {
            if (-not [ForgeSchema]::HasProp($source, $section)) { continue }
            if (-not $source.$section) { continue }
            $map = $target[$section]
            foreach ($prop in $source.$section.PSObject.Properties) {
                $path = [ForgeSchema]::FormatPath([string]$prop.Value, $prefix)
                if ([string]::IsNullOrWhiteSpace($path)) { continue }
                $map[$prop.Name] = $path
            }
        }
    }

    # ---------- применение ----------

    [void]ApplyForgeChanges([PSCustomObject]$forgeData, [PSCustomObject]$packagesData) {
        $this.Load()

        $packages = @()
        if ($packagesData -and $packagesData.packages) { $packages = @($packagesData.packages) }
        $useCommon = [ForgeSchema]::ResolveUseCommon($forgeData, $packages)

        $infoNode = $this.EnsureNode("userAddonInfo")
        $this.SetChildText($infoNode, "useCommonScripts", $useCommon.ToString().ToLower())

        if ($forgeData -and $forgeData.userAddonInfo) {
            $addonVersion = $forgeData.userAddonInfo.version
            $addonAuthor  = $forgeData.userAddonInfo.author
            if (-not [string]::IsNullOrWhiteSpace($addonVersion)) {
                $this.SetChildText($infoNode, "version", $addonVersion.ToString().Trim())
            }
            if (-not [string]::IsNullOrWhiteSpace($addonAuthor)) {
                $this.SetChildText($infoNode, "author", $addonAuthor.ToString().Trim())
            }
        }

        $scripts = [System.Collections.Specialized.OrderedDictionary]::new()
        $styles  = [System.Collections.Generic.List[string]]::new()
        $groups  = @{}
        foreach ($section in [ForgeSchema]::GroupSections) {
            $groups[$section] = [System.Collections.Specialized.OrderedDictionary]::new()
        }

        # Порядок: сначала библиотеки, затем аддон, его значения переопределяют совпавшие группы
        foreach ($pkg in $packages) {
            $prefix = [ForgeSchema]::GetPrefix($pkg)
            $this.CollectScripts($scripts, $pkg, $prefix)
            $this.CollectStyles($styles, $pkg, $prefix)
            $this.CollectGroups($groups, $pkg, $prefix)
        }
        $this.CollectScripts($scripts, $forgeData, "")
        $this.CollectStyles($styles, $forgeData, "")
        $this.CollectGroups($groups, $forgeData, "")

        if ($useCommon) {
            foreach ($key in @($scripts.Keys | Where-Object { $_ -match '^/?Mods/SampleCommon' })) { $scripts.Remove($key) }
            foreach ($path in @($styles | Where-Object { $_ -match '^/?Mods/SampleCommon' })) { [void]$styles.Remove($path) }
            foreach ($section in [ForgeSchema]::GroupSections) {
                $map = $groups[$section]
                foreach ($key in @($map.Keys | Where-Object { $map[$_] -match '^/?Mods/SampleCommon' })) { $map.Remove($key) }
            }
        }

        $index = 0
        $rows = foreach ($key in $scripts.Keys) {
            [PSCustomObject]@{ File = $key; Priority = [double]$scripts[$key]; Index = $index++ }
        }
        $sorted = @($rows | Sort-Object -Property @{Expression={$_.Priority}; Descending=$true}, Index)
        $sortedPaths = [System.Collections.Generic.List[string]]::new()
        foreach ($row in $sorted) { $sortedPaths.Add($row.File) }

        $this.WriteHrefList([ForgeSchema]::ScriptSection, $sortedPaths)
        $this.WriteHrefList([ForgeSchema]::StyleSection, $styles)
        foreach ($section in [ForgeSchema]::GroupSections) {
            $this.WriteGroups($section, [ForgeSchema]::GroupItemName[$section], $groups[$section])
        }
    }
}