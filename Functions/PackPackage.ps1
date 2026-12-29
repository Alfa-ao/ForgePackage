# =============================================
# Functions/PackPackage.ps1
# =============================================
# Совпадение пути с маской, маска работает в пределах одного каталога
function Test-PackMask {
    param(
        [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)][string]$Mask
    )
    $maskSlash = $Mask.LastIndexOf('/')
    $maskDir   = if ($maskSlash -ge 0) { $Mask.Substring(0, $maskSlash) } else { '' }
    $maskName  = if ($maskSlash -ge 0) { $Mask.Substring($maskSlash + 1) } else { $Mask }
    
    $pathSlash = $Path.LastIndexOf('/')
    $pathDir   = if ($pathSlash -ge 0) { $Path.Substring(0, $pathSlash) } else { '' }
    $pathName  = if ($pathSlash -ge 0) { $Path.Substring($pathSlash + 1) } else { $Path }
    
    if ($pathDir -ne $maskDir) { return $false }
    if ($maskName -notmatch '\*') { return ($pathName -eq $maskName) }
    
    $regex = '^' + [regex]::Escape($maskName).Replace('\*', '.*') + '$'
    return ($pathName -match $regex)
}

# Локальное раскрытие forge.downloads по дереву с учетом .gitignore
function Get-PackFileList {
    param(
        [Parameter(Mandatory)][string]$RootPath,
        [Parameter(Mandatory)][string[]]$Downloads,
        [Parameter(Mandatory)][ForgeConfig]$Config
    )
    $scan = @(Get-ForgeScanFiles -RootPath $RootPath `
        -ExcludeDirs $Config.ScanExcludeDirs `
        -ExcludeFiles $Config.ScanExcludeFiles)
    
    $paths = [System.Collections.Generic.List[string]]::new()
    foreach ($file in $scan) {
        if (-not $file.Allowed) { continue }
        $rel = if ($file.Dir) { "$($file.Dir)/$($file.Name)" } else { $file.Name }
        $paths.Add($rel)
    }
    
    $result = [System.Collections.Generic.List[string]]::new()
    foreach ($item in $Downloads) {
        $mask = [string]$item
        if ([string]::IsNullOrWhiteSpace($mask)) { continue }
        $mask = $mask.Replace('\', '/').Trim().TrimStart('/')
        
        if ($mask -match '^Mods/SampleCommon') {
            Write-Host "  -> SampleCommon вне пакета: $mask" -ForegroundColor DarkGray
            continue
        }
        
        $matched = 0
        foreach ($path in $paths) {
            if (-not (Test-PackMask -Path $path -Mask $mask)) { continue }
            if ($result -notcontains $path) { $result.Add($path) }
            $matched++
        }
        
        if ($matched -eq 0) {
            Write-Host "  -> Нет совпадений: $mask" -ForegroundColor Red
        } else {
            Write-Host "  -> $mask : $matched" -ForegroundColor DarkGray
        }
    }
    return [string[]]@($result | Sort-Object)
}

# Сборка архива по forge.downloads, запись package в манифест
function Invoke-ForgePack {
    param(
        [Parameter(Mandatory)][string]$RootPath,
        [Parameter(Mandatory)][ForgeConfig]$Config,
        [string]$GameInstallPath,
        [string]$Tag
    )
    $folder = [System.IO.DirectoryInfo]::new($RootPath)
    $forgePath = Join-Path $RootPath "forge.json"
    
    if (-not (Test-Path $forgePath)) {
        Write-Host "forge.json не найден: $forgePath" -ForegroundColor Red
        return
    }
    
    $mgr = [ForgeJsonManager]::new($forgePath)
    if (-not $mgr.IsCompatible($Config.ForgeVersion)) {
        Write-Host "Версия forge.json несовместима с $($Config.ForgeVersion)." -ForegroundColor Red
        return
    }
    
    # Актуальная версия API перед сборкой
    if (-not [string]::IsNullOrWhiteSpace($GameInstallPath)) {
        Sync-ForgeApiVersion -ForgeMgr $mgr -GameInstallPath $GameInstallPath
    }
    
    $forge = $mgr.Data
    $downloads = @()
    if ($forge.forge -and $forge.forge.downloads) { $downloads = @($forge.forge.downloads) }
    
    if ($downloads.Count -eq 0) {
        Write-Host "Секция forge.downloads пуста, сборка невозможна." -ForegroundColor Red
        return
    }
    
    $rootName = if ($forge.name -and -not [string]::IsNullOrWhiteSpace([string]$forge.name)) {
        [string]$forge.name
    } else {
        $folder.Name
    }
    
    # Тег релиза, по умолчанию версия из userAddonInfo
    $defaultTag = 'v1.0.0'
    if ($forge.userAddonInfo -and $forge.userAddonInfo.version) {
        $parsed = [ForgeVersion]::Parse([string]$forge.userAddonInfo.version)
        if ($null -ne $parsed) { $defaultTag = $parsed.ToTag() }
    }
    
    if ([string]::IsNullOrWhiteSpace($Tag)) {
        $answer = Read-Host "Тег релиза [$defaultTag]"
        $Tag = if ([string]::IsNullOrWhiteSpace($answer)) { $defaultTag } else { $answer.Trim() }
    }
    
    $Tag = $Tag.Trim()
    if ($null -eq [ForgeVersion]::Parse($Tag)) {
        Write-Host "  [!] Тег '$Tag' не разобран. Формат: [v]N[.N[.N[.N]]][-суффикс]." -ForegroundColor Yellow
        Write-Host "      Ограничения ^ и ~ для такого тега работать не будут." -ForegroundColor Yellow
    }
    
    Write-Host ""
    Write-WarningBlock -Text "Pack: сборка архива по forge.downloads"
    
    $files = @(Get-PackFileList -RootPath $RootPath -Downloads $downloads -Config $Config)
    if ($files.Count -eq 0) {
        Write-Host "Файлы для архива не найдены." -ForegroundColor Red
        return
    }
    
    $tempRoot = Join-Path $env:TEMP "ForgePackage\$([guid]::NewGuid().ToString('N'))"
    $stageDir = Join-Path $tempRoot $rootName
    try {
        New-Item -ItemType Directory -Path $stageDir -Force | Out-Null
        foreach ($rel in $files) {
            $source = Join-Path $RootPath ($rel -replace '/', '\')
            $target = Join-Path $stageDir ($rel -replace '/', '\')
            $targetDir = Split-Path $target -Parent
            if (-not (Test-Path $targetDir)) {
                New-Item -ItemType Directory -Path $targetDir -Force | Out-Null
            }
            Copy-Item -LiteralPath $source -Destination $target -Force
        }
        
        # Папка dist создается внутри корневого каталога аддона или библиотеки
        $distDir = Join-Path $RootPath "dist"
        if (-not (Test-Path $distDir)) {
            New-Item -ItemType Directory -Path $distDir -Force | Out-Null
        }
        
        $zipName = "$rootName-$Tag-forge.zip"
        $zipPath = Join-Path $distDir $zipName
        if (Test-Path $zipPath) { Remove-Item -LiteralPath $zipPath -Force }
        
        Add-Type -AssemblyName System.IO.Compression.FileSystem
        [System.IO.Compression.ZipFile]::CreateFromDirectory(
            $stageDir,
            $zipPath,
            [System.IO.Compression.CompressionLevel]::Optimal,
            $true)
        
        $size = (Get-Item -LiteralPath $zipPath).Length
        $hash = (Get-FileHash -LiteralPath $zipPath -Algorithm SHA256).Hash.ToLower()
        
        if (-not $forge.forge) {
            $forge | Add-Member -NotePropertyName 'forge' -NotePropertyValue ([PSCustomObject]@{}) -Force
        }
        
        $package = [PSCustomObject]@{
            name   = $zipName
            size   = $size
            sha256 = $hash
        }
        $forge.forge | Add-Member -NotePropertyName 'package' -NotePropertyValue $package -Force
        $mgr.Save()
        
        $manifestCopy = Join-Path $distDir 'forge.json'
        Copy-Item -LiteralPath $forgePath -Destination $manifestCopy -Force
        
        Write-Host ""
        Write-Log "Pack" $zipName "Green" "Gray"
        Write-Host "  Файлов: $($files.Count)" -ForegroundColor DarkGray
        Write-Host "  Размер: $size байт" -ForegroundColor DarkGray
        Write-Host "  SHA256: $hash" -ForegroundColor DarkGray
        Write-Host ""
        Write-Host "  Архив:    $zipPath" -ForegroundColor Gray
        Write-Host "  Манифест: $manifestCopy" -ForegroundColor Gray
        Write-Host "  Оба файла прикрепить к Assets релиза '$Tag'." -ForegroundColor Yellow
    } catch {
        Write-Host "Ошибка сборки: $($_.Exception.Message)" -ForegroundColor Red
    } finally {
        if (Test-Path $tempRoot) {
            Remove-Item -LiteralPath $tempRoot -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
}