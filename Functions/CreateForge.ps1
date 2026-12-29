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
        [string]$GameInstallPath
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
    $forge = [ordered]@{}
    $forge["version"] = $Config.ForgeVersion
    # userAddonInfo
    $info = [ordered]@{}
    Write-Host "  -> Определение 'userAddonInfo'..." -ForegroundColor Gray
    # userAddonInfo.version
    Write-Host "    -> Определение 'version'..." -ForegroundColor DarkGray
    $addonVersion = $null
    if ($xml -and $xml.UIAddon.userAddonInfo.version) {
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
    $authorName = $null
    if ($xml -and $xml.UIAddon.userAddonInfo.author) {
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
    # require
    $require = [ordered]@{}
    Write-Host "  -> Определение 'require'..." -ForegroundColor Gray
    # require.api
    Write-Host "    -> Определение 'api'..." -ForegroundColor DarkGray
    $apiVersion = Get-GameApiVersion -GameInstallPath $GameInstallPath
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
    $require["useCommonScripts"] = $useCommon
    Write-Host "      -> $($require['useCommonScripts'])" -ForegroundColor Green
    # require.[Packages]
    Write-Host "  -> Определение 'Packages'..." -ForegroundColor Gray
    if (Test-Path $Context.PackagesJsonPath) {
        try {
            $packagesJson = Get-Content $Context.PackagesJsonPath -Raw -Encoding UTF8 | ConvertFrom-Json
            if ($packagesJson.version -eq $Config.PackagesVersion) {
                foreach ($pkg in @($packagesJson.packages)) {
                    if (-not $pkg.tag) { continue }
                    $isRoot = (-not $pkg.requiredBy -or @($pkg.requiredBy) -contains 'forge')
                    if (-not $isRoot) { continue }
                    $spec = if ($pkg.constraints) { [string]@($pkg.constraints)[0] } else { [string]$pkg.version }
                    $require[$pkg.tag] = $spec
                    Write-Host "    -> Add require: $($pkg.tag) [$spec]" -ForegroundColor Yellow
                }
            } else {
                Write-Host "    [!] Версия packages.json несовместима." -ForegroundColor Yellow
            }
        } catch {
            Write-Host "    [!] Ошибка чтения packages.json." -ForegroundColor Yellow
        }
    }
    $forge["require"] = $require
    
    
    # ScriptFileRefs
    $scripts = [ordered]@{}
    Write-Host "  -> Определение 'ScriptFileRefs'..." -ForegroundColor Gray
    foreach ($ref in [XdbManager]::ReadHrefList($xml, [ForgeSchema]::ScriptSection)) {
        if ($ref -match "^Packages/") { continue }
        $priority = 10
        if ([ForgeContext]::CommonScriptsPriority.ContainsKey($ref)) {
            $priority = [ForgeContext]::CommonScriptsPriority[$ref]
        }
        $scripts[$ref] = $priority
        Write-Host "    -> Add file: " -ForegroundColor Green -NoNewline
        Write-Host "$($ref): [Priority: $priority]" -ForegroundColor Yellow
    }

    # Прерывание при отсутствии скриптов (секция обязательна по документации)
    if ($scripts.Count -eq 0) {
        Write-Host ""
        Write-WarningBlock -Text "Ошибка: Не найдено ни одного скрипта."
        Write-Host "  Секция <ScriptFileRefs> обязательна для работы аддона." -ForegroundColor Red
        Write-Host "  Проверьте XDB или добавьте Lua-файлы в папку аддона." -ForegroundColor Red
        Read-Host "Нажмите Enter для выхода"
        Stop-Process -Id $PID -Force
    }

    $forge[[ForgeSchema]::ScriptSection] = $scripts
    
    
    # Единый обход дерева для styleSheets и forge.downloads
    Write-Host "  -> Сканирование дерева аддона..." -ForegroundColor DarkYellow
    $scanFiles = @(Get-ForgeScanFiles -RootPath $Context.SelectedAddon.FullName `
        -ExcludeDirs $Config.ScanExcludeDirs `
        -ExcludeFiles $Config.ScanExcludeFiles)
    # styleSheets
    $styles = [System.Collections.Generic.List[string]]::new()
    foreach ($href in [XdbManager]::ReadHrefList($xml, [ForgeSchema]::StyleSection)) {
        if ($href -match "^/?Packages/") { continue }
        $styles.Add($href)
    }
    # Файлы .(WidgetCss).xdb из дерева дополняют секцию
    $known = @($styles | ForEach-Object { $_.Replace('\', '/').TrimStart('/').ToLower() })
    foreach ($path in (Get-ForgeStyleSheets -ScanFiles $scanFiles)) {
        $key = $path.Replace('\', '/').TrimStart('/').ToLower()
        if ($known -contains $key) { continue }
        $styles.Add($path)
        $known += $key
        Write-Host "    -> Add styleSheet: " -ForegroundColor Green -NoNewline
        Write-Host "$path" -ForegroundColor Yellow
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
            $clean[$key] = $href
        }
        if ($clean.Count -gt 0) {
            $forge[$section] = $clean
            Write-Host "  -> ${section}: $($clean.Count)" -ForegroundColor DarkGray
        }
    }
    $downloads = @(Get-ForgeDownloadList -RootPath $Context.SelectedAddon.FullName `
        -ExcludeDirs $Config.ScanExcludeDirs `
        -ExcludeFiles $Config.ScanExcludeFiles `
        -MinFilesForWildcard $Config.WildcardMinFiles `
        -ScanFiles $scanFiles)
    if ($downloads.Count -gt 0) {
        $forge["forge"] = [ordered]@{ downloads = [string[]]$downloads }
        foreach ($item in $downloads) {
            Write-Host "    -> $item" -ForegroundColor DarkGray
        }
        Write-Host "  -> forge.downloads: $($downloads.Count)" -ForegroundColor Green
    } else {
        Write-Host "  -> Файлы не найдены." -ForegroundColor Yellow
    }
    Write-Host "Сохранение JSON..." -ForegroundColor Gray
    $mgr = [ForgeJsonManager]::new($Context.ForgeJsonPath)
    $mgr.Data = [PSCustomObject]$forge
    $mgr.Save()
    Write-Host "Файл forge.json успешно создан." -ForegroundColor Yellow
}

# Генерация forge.json для библиотеки
function New-LibraryForgeJson {
    param(
        [System.IO.DirectoryInfo]$Root,
        [ForgeConfig]$Config
    )
    Write-WarningBlock -Text "Create: генерация forge.json $($Config.ForgeVersion)"
    $forge = [ordered]@{}
    $forge["version"] = $Config.ForgeVersion
    # name
    Write-Host "  -> Определение 'name'..." -ForegroundColor Gray
    $forge["name"] = $Root.Name
    Write-Host "    -> $($forge['name'])" -ForegroundColor Green
    # type
    Write-Host "  -> Определение 'type'..." -ForegroundColor Gray
    $forge["type"] = "Library"
    Write-Host "    -> $($forge['type'])" -ForegroundColor Green
    # Единый обход дерева для ScriptFileRefs, styleSheets и forge.downloads
    Write-Host "  -> Сканирование дерева библиотеки..." -ForegroundColor DarkYellow
    $scanFiles = @(Get-ForgeScanFiles -RootPath $Root.FullName `
        -ExcludeDirs $Config.ScanExcludeDirs `
        -ExcludeFiles $Config.ScanExcludeFiles)
    
    
    
    # ScriptFileRefs
    $scripts = [ordered]@{}
    Write-Host "  -> Определение 'ScriptFileRefs'..." -ForegroundColor Gray
    $luaPaths = [System.Collections.Generic.List[string]]::new()
    foreach ($file in $scanFiles) {
        if (-not $file.Allowed) { continue }
        if ($file.Name -notmatch '\.lua$') { continue }
        $rel = if ($file.Dir) { "$($file.Dir)/$($file.Name)" } else { $file.Name }
        $luaPaths.Add($rel)
    }
    foreach ($path in ($luaPaths | Sort-Object)) {
        $scripts[$path] = 20
        Write-Host "    -> Add file: " -ForegroundColor Green -NoNewline
        Write-Host "$($path): [Priority: 20]" -ForegroundColor Yellow
    }

    # Прерывание при отсутствии скриптов (секция обязательна по документации)
    if ($scripts.Count -eq 0) {
        Write-Host ""
        Write-WarningBlock -Text "Ошибка: Не найдено ни одного Lua-файла."
        Write-Host "  Секция <ScriptFileRefs> обязательна для работы библиотеки." -ForegroundColor Red
        Write-Host "  Добавьте .lua файлы в выбранную папку." -ForegroundColor Red
        Read-Host "Нажмите Enter для выхода"
        Stop-Process -Id $PID -Force
    }

    $forge[[ForgeSchema]::ScriptSection] = $scripts
    
    
    # styleSheets
    $styles = [System.Collections.Generic.List[string]]::new()
    foreach ($path in (Get-ForgeStyleSheets -ScanFiles $scanFiles)) {
        $styles.Add($path)
        Write-Host "    -> Add styleSheet: " -ForegroundColor Green -NoNewline
        Write-Host "$path" -ForegroundColor Yellow
    }
    if ($styles.Count -gt 0) {
        $forge[[ForgeSchema]::StyleSection] = [string[]]$styles.ToArray()
        Write-Host "  -> styleSheets: $($styles.Count)" -ForegroundColor DarkGray
    }
    
    Write-Host "  -> Определение 'forge'..." -ForegroundColor Gray
    # forge.downloads
    $downloads = @(Get-ForgeDownloadList -RootPath $Root.FullName `
        -ExcludeDirs $Config.ScanExcludeDirs `
        -ExcludeFiles $Config.ScanExcludeFiles `
        -MinFilesForWildcard $Config.WildcardMinFiles `
        -ScanFiles $scanFiles)
    if ($downloads.Count -gt 0) {
        $forge["forge"] = [ordered]@{ downloads = [string[]]$downloads }
        foreach ($item in $downloads) {
            Write-Host "    -> Add forge.downloads: " -ForegroundColor Green -NoNewline
            Write-Host "$item" -ForegroundColor Yellow
        }
    } else {
        Write-Host "  -> Файлы не найдены." -ForegroundColor Yellow
    }
    $forgeJsonPath = Join-Path $Root.FullName "forge.json"
    Write-Host "Сохранение forge.json..." -ForegroundColor Gray
    $mgr = [ForgeJsonManager]::new($forgeJsonPath)
    $mgr.Data = [PSCustomObject]$forge
    $mgr.Save()
    Write-Host "Файл forge.json успешно создан." -ForegroundColor Green
}