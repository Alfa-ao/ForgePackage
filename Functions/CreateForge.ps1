# =============================================
# Functions/CreateForge.ps1
# =============================================

# Чтение версии API из game.version
function Get-GameApiVersion {
    param([string]$GameInstallPath)
    $gameVersionFile = Join-Path $GameInstallPath "Profiles\game.version"
    $apiVersion = $null
    if (Test-Path $gameVersionFile) {
        try {
            $stream = [System.IO.File]::OpenRead($gameVersionFile)
            $stream.Seek(8, [System.IO.SeekOrigin]::Begin) | Out-Null
            $length = $stream.ReadByte()
            $stream.Close()
            if ($length -gt 0) {
                $stream = [System.IO.File]::OpenRead($gameVersionFile)
                $stream.Seek(12, [System.IO.SeekOrigin]::Begin) | Out-Null
                $buffer = New-Object byte[] $length
                $bytesRead = $stream.Read($buffer, 0, $length)
                $stream.Close()
                if ($bytesRead -eq $length) {
                    $apiVersion = [System.Text.Encoding]::ASCII.GetString($buffer)
                }
            }
        } catch {
            Write-Host "  -> Ошибка чтения game.version." -ForegroundColor Yellow
        }
    }
    return $apiVersion
}

function Sync-ForgeApiVersion {
    param(
        [ForgeJsonManager]$ForgeMgr,
        [string]$GameInstallPath
    )
    if (-not $ForgeMgr.Data) { return }
    $actualApi = Get-GameApiVersion -GameInstallPath $GameInstallPath
    if ([string]::IsNullOrWhiteSpace($actualApi)) {
        Write-Host "  -> Не удалось получить актуальную версию API." -ForegroundColor Yellow
        return
    }
    if (-not $ForgeMgr.Data.require) {
        $ForgeMgr.Data | Add-Member -NotePropertyName "require" -NotePropertyValue ([PSCustomObject]@{}) -Force
    }
    $currentApi = $ForgeMgr.Data.require.api
    if ($currentApi -ne $actualApi) {
        Write-Host "  -> Update version: '$currentApi' -> '$actualApi'" -ForegroundColor DarkGray
        $ForgeMgr.Data.require | Add-Member -NotePropertyName "api" -NotePropertyValue $actualApi -Force
        $ForgeMgr.Save()
    }
}

function New-ForgeJson {
    param(
        [ForgeContext]$Context,
        [ForgeConfig]$Config,
        [string]$GameInstallPath,
        [PSCustomObject]$LegacyData
    )

    $answer = Read-Host "Создать forge.json? (Y/N)"
    if ($answer -notmatch '^[Yy1]$') { Stop-Process -Id $PID -Force }

    Write-WarningBlock -Text "Create: генерация forge.json $($Config.ForgeVersion)"

    $xml = $null
    if (Test-Path $Context.XdbPath) {
        try {
            $doc = [xml](Get-Content $Context.XdbPath -Encoding UTF8 -ErrorAction Stop)
            $xml = $doc
        } catch {
            Write-Host "  -> Ошибка чтения UIAddon." -ForegroundColor Yellow
        }
    }

    # Наследование данных прежнего файла
    # (HELP) в будущем удалить поддержку логики
    $legacyPriority = @{}
    $legacyRequire  = $null
    $legacyVersion  = $null
    $legacyAuthor   = $null
    if ($LegacyData) {
        $legacyScripts = $null
        if ($LegacyData.PSObject.Properties['ScriptFileRefs']) { $legacyScripts = $LegacyData.ScriptFileRefs }
        elseif ($LegacyData.PSObject.Properties['files']) { $legacyScripts = $LegacyData.files }
        if ($legacyScripts) {
            foreach ($prop in $legacyScripts.PSObject.Properties) {
                $key = $prop.Name.Replace('\', '/').TrimStart('/')
                $legacyPriority[$key] = $prop.Value
            }
        }
        $legacyRequire = $LegacyData.require
        if ($LegacyData.PSObject.Properties['userAddonInfo'] -and $LegacyData.userAddonInfo) {
            $legacyVersion = $LegacyData.userAddonInfo.version
            $legacyAuthor  = $LegacyData.userAddonInfo.author
        } else {
            $legacyVersion = $LegacyData.version
            if ($LegacyData.PSObject.Properties['author']) { $legacyAuthor = $LegacyData.author }
            elseif ($LegacyData.PSObject.Properties['authors'] -and $LegacyData.authors) {
                $first = @($LegacyData.authors)[0]
                if ($first -is [string]) { $legacyAuthor = $first }
                elseif ($first.name) { $legacyAuthor = $first.name }
            }
        }
    }

    $forge = [ordered]@{}
    $forge["version"] = $Config.ForgeVersion

    # userAddonInfo
    $info = [ordered]@{}
    Write-Host "  -> Определение 'userAddonInfo'..." -ForegroundColor Gray
    
    # userAddonInfo.version
    Write-Host "    -> Определение 'version'..." -ForegroundColor DarkGray
    $addonVersion = $legacyVersion
    if ([string]::IsNullOrWhiteSpace($addonVersion) -and $xml -and $xml.UIAddon.userAddonInfo.version) {
        $rawVersion = [string]$xml.UIAddon.userAddonInfo.version
        $numVersion = 0.0
        if ([double]::TryParse($rawVersion, [System.Globalization.NumberStyles]::Float, [System.Globalization.CultureInfo]::InvariantCulture, [ref]$numVersion)) {
            if ($numVersion -gt 0) { $addonVersion = $rawVersion }
        } elseif ($rawVersion -ne "0") {
            $addonVersion = $rawVersion
        }
    }
    if ([string]::IsNullOrWhiteSpace($addonVersion)) {
        Write-Host "      -> Версия аддона не найдена." -ForegroundColor Yellow
        $addonVersion = Read-Host "      Введите версию аддона"
        if ([string]::IsNullOrWhiteSpace($addonVersion)) { $addonVersion = "1.0.0" }
    }
    $info["version"] = [string]$addonVersion
    Write-Host "      -> $addonVersion" -ForegroundColor Green

    # userAddonInfo.author
    Write-Host "    -> Определение 'author'..." -ForegroundColor DarkGray
    $authorName = $legacyAuthor
    if ([string]::IsNullOrWhiteSpace($authorName) -and $xml -and $xml.UIAddon.userAddonInfo.author) {
        $authorName = [string]$xml.UIAddon.userAddonInfo.author
    }
    if ([string]::IsNullOrWhiteSpace($authorName)) {
        Write-Host "      -> Автор не найден." -ForegroundColor Yellow
        $authorName = Read-Host "      Введите имя автора"
        if ([string]::IsNullOrWhiteSpace($authorName)) { $authorName = "Unknown" }
    }
    $info["author"] = [string]$authorName
    Write-Host "      -> $authorName" -ForegroundColor Green
    
    $forge["userAddonInfo"] = $info
    
    # name
    Write-Host "  -> Определение 'name'..." -ForegroundColor Gray
    $forge["name"] = $Context.SelectedAddon.Name
    Write-Host "    -> $($forge['name'])" -ForegroundColor Green
    
    # type
    Write-Host "  -> Определение 'type'..." -ForegroundColor Gray
    $forge["type"] = "Addon"
    Write-Host "    -> $($forge['type'])" -ForegroundColor Green
    
    # license
    Write-Host "  -> Определение 'license'..." -ForegroundColor Gray
    $forge["license"] = "MIT"
    Write-Host "    -> $($forge['license'])" -ForegroundColor Green

    # require
    $require = [ordered]@{}
    Write-Host "  -> Определение 'require'..." -ForegroundColor Gray
    
    # require.api
    Write-Host "    -> Определение 'api'..." -ForegroundColor DarkGray
    $apiVersion = Get-GameApiVersion -GameInstallPath $GameInstallPath
    # (HELP) в будущем удалить поддержку логики
    if ([string]::IsNullOrWhiteSpace($apiVersion) -and $legacyRequire) { $apiVersion = $legacyRequire.api }
    if ([string]::IsNullOrWhiteSpace($apiVersion)) {
        Write-Host "      -> Версия API не найдена." -ForegroundColor Yellow
        $apiVersion = Read-Host "      Введите версию API"
        if ([string]::IsNullOrWhiteSpace($apiVersion)) { $apiVersion = "0.0.0" }
    }
    $require["api"] = $apiVersion
    Write-Host "      -> $($require['api'])" -ForegroundColor Green
    
    # require.useCommonScripts
    Write-Host "    -> Определение 'useCommonScripts'..." -ForegroundColor DarkGray
    $useCommon = $false
    if ($xml -and $xml.UIAddon.userAddonInfo.useCommonScripts -eq 'true') { $useCommon = $true }
    # (HELP) в будущем удалить поддержку логики
    elseif ($legacyRequire -and $legacyRequire.useCommonScripts -eq $true) { $useCommon = $true }
    $require["useCommonScripts"] = $useCommon
    Write-Host "      -> $($require['useCommonScripts'])" -ForegroundColor Green
    
    # require.[Packages]
    Write-Host "  -> Определение 'Packages'..." -ForegroundColor Gray
    if (Test-Path $Context.PackagesJsonPath) {
        try {
            $packagesJson = Get-Content $Context.PackagesJsonPath -Raw -Encoding UTF8 | ConvertFrom-Json
            if ($packagesJson.version -eq $Config.PackagesVersion) {
                foreach ($pkg in @($packagesJson.packages)) {
                    if ($pkg -and $pkg.tag -and $pkg.version) {
                        $require[$pkg.tag] = $pkg.version
                        Write-Host "    -> Add require: " -ForegroundColor Green -NoNewline
                        Write-Host "$($pkg.tag) [$($pkg.version)]" -ForegroundColor Yellow
                    }
                }
            } else {
                Write-Host "    [!] " -ForegroundColor Red -NoNewline
                Write-Host "Warning: У пакета отсутствуют tag или version." -ForegroundColor Yellow
                
                Write-Host "    [!] Версия packages.json несовместима." -ForegroundColor Yellow
            }
        } catch {
            Write-Host "    [!] Ошибка чтения packages.json." -ForegroundColor Yellow
        }
    }
    # (HELP) в будущем удалить поддержку логики
    if ($legacyRequire) {
        foreach ($prop in $legacyRequire.PSObject.Properties) {
            if ($prop.Name -in @('api', 'useCommonScripts')) { continue }
            if ($prop.Name -notmatch "^[^/]+/[^/]+$") { continue }
            if ($require.Contains($prop.Name)) { continue }
            $require[$prop.Name] = $prop.Value
            Write-Host "    -> Add require (legacy): " -ForegroundColor Green -NoNewline
            Write-Host "$($prop.Name) [$($prop.Value)]" -ForegroundColor Yellow
        }
    }
    $forge["require"] = $require

    # ScriptFileRefs
    $scripts = [ordered]@{}
    Write-Host "  -> Определение 'ScriptFileRefs'..." -ForegroundColor Gray
    foreach ($ref in [XdbManager]::ReadHrefList($xml, [ForgeSchema]::ScriptSection)) {
        if ($ref -match "^Packages/") { continue }
        $key = $ref #.TrimStart('/')
        $priority = 10
        if ($legacyPriority.ContainsKey($key)) { $priority = $legacyPriority[$key] }
        if ([ForgeContext]::CommonScriptsPriority.ContainsKey($ref)) {
            $priority = [ForgeContext]::CommonScriptsPriority[$ref]
        }
        $scripts[$key] = $priority
        Write-Host "    -> Add file: " -ForegroundColor Green -NoNewline
        Write-Host "$($key): [Priority: $priority]" -ForegroundColor Yellow
    }
    $forge[[ForgeSchema]::ScriptSection] = $scripts

    # styleSheets
    $styles = [System.Collections.Generic.List[string]]::new()
    foreach ($href in [XdbManager]::ReadHrefList($xml, [ForgeSchema]::StyleSection)) {
        if ($href -match "^/?Packages/") { continue }
        #$styles.Add($href.TrimStart('/'))
        $styles.Add($href)
    }
    if ($styles.Count -gt 0) {
        $forge[[ForgeSchema]::StyleSection] = [string[]]$styles.ToArray()
        Write-Host "  -> styleSheets: $($styles.Count)" -ForegroundColor DarkGray
    }

    # Группы ресурсов
    foreach ($section in [ForgeSchema]::GroupSections) {
        $map = [XdbManager]::ReadGroups($xml, $section, [ForgeSchema]::GroupItemName[$section])
        $clean = [ordered]@{}
        foreach ($key in $map.Keys) {
            $href = [string]$map[$key]
            if ($href -match "^/?Packages/") { continue }
            #$clean[$key] = $href.TrimStart('/')
            $clean[$key] = $href
        }
        if ($clean.Count -gt 0) {
            $forge[$section] = $clean
            Write-Host "  -> ${section}: $($clean.Count)" -ForegroundColor DarkGray
        }
    }
    
    $mgr = [ForgeJsonManager]::new($Context.ForgeJsonPath)
    $mgr.Data = [PSCustomObject]$forge
    $mgr.Save()
    Write-Host "Файл forge.json успешно создан." -ForegroundColor Yellow

    # ForgeAddons для лаунчера
    $scanAnswer = Read-Host "Сканирование файлов для лаунчера (ForgeAddons)? (Y/N)"
    if ($scanAnswer -match '^[Yy1]$') {
        Write-Host "  -> Сканирование дерева аддона..." -ForegroundColor DarkYellow
        $downloads = Get-ForgeDownloadList -RootPath $Context.SelectedAddon.FullName `
            -ExcludeDirs $Config.ScanExcludeDirs `
            -ExcludeFiles $Config.ScanExcludeFiles `
            -MinFilesForWildcard $Config.WildcardMinFiles
        if ($downloads.Count -gt 0) {
            $forge["ForgeAddons"] = [ordered]@{ downloads = [string[]]$downloads }
            foreach ($item in $downloads) {
                Write-Host "    -> $item" -ForegroundColor DarkGray
            }
            Write-Host "  -> ForgeAddons.downloads: $($downloads.Count)" -ForegroundColor Green
        } else {
            Write-Host "  -> Подходящие файлы не найдены." -ForegroundColor Yellow
        }
    }

    Write-Host "Сохранение JSON..." -ForegroundColor Gray
    $mgr = [ForgeJsonManager]::new($Context.ForgeJsonPath)
    $mgr.Data = [PSCustomObject]$forge
    $mgr.Save()
}