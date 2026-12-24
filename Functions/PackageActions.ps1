# =============================================
# Functions/PackageActions.ps1
# =============================================
function Get-PackageFilePaths {
    param([PSCustomObject]$PackageData)
    return [ForgeSchema]::CollectFiles($PackageData)
}
# Удаление файлов пакета и опустевших каталогов
function Remove-PackageFiles {
    param(
        [ForgeContext]$Ctx,
        [string]$Owner,
        [string]$Repo,
        [PSCustomObject]$Package
    )
    $name = if ($Package -and -not [string]::IsNullOrWhiteSpace($Package.name)) { $Package.name } else { $Repo }
    $relPath  = "Packages/$Owner/$name"
    $localDir = Join-Path $Ctx.SelectedAddon.FullName $relPath
    
    if (-not (Test-Path $localDir)) { return }

    # Собираются все файлы, подлежащие удалению
    $filesToDelete = [System.Collections.Generic.List[string]]::new()
    
    # Структурные файлы из схемы (ScriptFileRefs, styleSheets и т.д.)
    foreach ($file in [ForgeSchema]::CollectFiles($Package)) {
        if ($file -notmatch '^/?Mods/SampleCommon' -and $filesToDelete -notcontains $file) {
            $filesToDelete.Add($file)
        }
    }
    
    # Файлы скачанные по forge.downloads
    if ($Package.PSObject.Properties['installedFiles']) {
        foreach ($file in @($Package.installedFiles)) {
            if ($filesToDelete -notcontains $file) {
                $filesToDelete.Add($file)
            }
        }
    }

    # Удаление файлов
    foreach ($file in $filesToDelete) {
        $filePath = Join-Path $localDir $file
        if (Test-Path $filePath) {
            Remove-Item -LiteralPath $filePath -Force -ErrorAction SilentlyContinue
            Write-Host "  -> Removed file: $file" -ForegroundColor DarkGray
        }
    }

    # Очистка пустых каталогов
    Get-ChildItem -LiteralPath $localDir -Directory -Recurse -Force -ErrorAction SilentlyContinue |
        Sort-Object { $_.FullName.Length } -Descending |
        ForEach-Object {
            $items = Get-ChildItem -LiteralPath $_.FullName -Force -ErrorAction SilentlyContinue
            if ($null -eq $items -or $items.Count -eq 0) {
                Remove-Item -LiteralPath $_.FullName -Force -ErrorAction SilentlyContinue
            }
        }
    
    # Проверка на посторонние файлы
    $rest = Get-ChildItem -LiteralPath $localDir -Force -ErrorAction SilentlyContinue
    if ($null -eq $rest -or $rest.Count -eq 0) {
        Remove-Item -LiteralPath $localDir -Force -ErrorAction SilentlyContinue
        Write-Host "  -> Removed folder: $relPath" -ForegroundColor DarkGray
        
        $ownerDir = Split-Path -Path $localDir -Parent
        if (Test-Path $ownerDir) {
            $ownerItems = Get-ChildItem -LiteralPath $ownerDir -Force -ErrorAction SilentlyContinue
            if ($null -eq $ownerItems -or $ownerItems.Count -eq 0) {
                Remove-Item -LiteralPath $ownerDir -Force -ErrorAction SilentlyContinue
                Write-Host "  -> Removed folder: $(Split-Path $ownerDir -Leaf)" -ForegroundColor DarkGray
            }
        }
    } else {
        $remaining = $rest | Select-Object -ExpandProperty Name
        Write-Host "  -> Папка $relPath содержит посторонние файлы, не удалена: $($remaining -join ', ')" -ForegroundColor Yellow
    }
}


function Sync-LockApiVersion {
    param(
        [PackageDownloader]$Downloader,
        [string]$GameInstallPath
    )
    $actualApi = Get-GameApiVersion -GameInstallPath $GameInstallPath
    if ([string]::IsNullOrWhiteSpace($actualApi)) { return }
    if (-not $Downloader.PackagesData) {
        $Downloader.PackagesData = [PSCustomObject]@{ version = "v2"; packages = [array]@() }
    }
    $current = "Undefined"
    if ($Downloader.PackagesData.PSObject.Properties['api']) { $current = $Downloader.PackagesData.api }
    if ($current -ne $actualApi) {
        Write-Host "  -> API: '$current' -> '$actualApi'" -ForegroundColor DarkGray
        $Downloader.PackagesData | Add-Member -NotePropertyName "api" -NotePropertyValue $actualApi -Force
    }
}
function Install-PackageDependencies {
    param([ForgeContext]$Ctx, [ForgeConfig]$Config)
    $forgeMgr = [ForgeJsonManager]::new($Ctx.ForgeJsonPath)
    if (-not $forgeMgr.Data -or -not $forgeMgr.Data.require) {
        Write-Host "  -> В forge.json отсутствует секция require." -ForegroundColor Yellow
        return
    }
    $requireNode = $forgeMgr.Data.require
    $downloader  = [PackageDownloader]::new($Ctx.PackagesJsonPath, $forgeMgr)
    if (-not $downloader.PackagesData) {
        $downloader.PackagesData = [PSCustomObject]@{
            version  = $Config.PackagesVersion
            packages = [array]@()
        }
    }
    Sync-LockApiVersion -Downloader $downloader -GameInstallPath $Ctx.GameInstallPath
    $installedCount = 0
    $skippedCount   = 0
    foreach ($prop in $requireNode.PSObject.Properties) {
        $tagName = $prop.Name
        $spec    = [string]$prop.Value
        if ($tagName -in @('api', 'useCommonScripts')) { continue }
        if ($tagName -notmatch "^[^/]+/[^/]+$") {
            Write-Host "  -> Некорректный формат тега (ожидается Owner/Repo): $tagName" -ForegroundColor Yellow
            $skippedCount++
            continue
        }
        Write-Host "  -> Check: $tagName [$spec]" -ForegroundColor DarkGray
        $downloader.ResolveTrueCasing($tagName)
        $resolvedTag = "$($downloader.ResolvedOwner)/$($downloader.ResolvedRepo)"
        $existingPkg = $downloader.FindPackage($resolvedTag)
        $downloader.AddConstraint($resolvedTag, $spec)
        $allSpecs = $downloader.GetConstraints($resolvedTag)
        # Стабильность лока. установленная версия подходит под все ограничения
        $lockedOk = $false
        if ($existingPkg) {
            $lockedOk = $true
            foreach ($s in $allSpecs) {
                if (-not [ForgeConstraint]::Test([string]$existingPkg.version, $s)) { $lockedOk = $false; break }
            }
        }
        $reqVersion = if ($lockedOk) { [string]$existingPkg.version } else { $downloader.ResolveVersion($resolvedTag, $spec) }
        if (-not $reqVersion) {
            Write-Host "     -> Нет тега под ограничение $spec." -ForegroundColor Red
            $skippedCount++
            continue
        }
        $reqSha = $downloader.Api.GetTagSha($downloader.ResolvedOwner, $downloader.ResolvedRepo, $reqVersion)
        $reqAssetId = $downloader.GetManifestAssetId($resolvedTag, $reqVersion)
        if ($downloader.IsPackageCurrent($existingPkg, $reqVersion, $reqSha, $reqAssetId)) {
            Write-Host "     -> Уже установлен (версия, SHA и Asset совпадают)." -ForegroundColor DarkGray
            $downloader.AddPackageMeta($resolvedTag, $spec, "forge")
            $skippedCount++
            continue
        }
        if ($existingPkg) {
            Remove-PackageFiles -Ctx $Ctx -Owner $downloader.ResolvedOwner -Repo $downloader.ResolvedRepo -Package $existingPkg
        }
        $remoteForge = $downloader.DownloadRemoteForge($resolvedTag, $reqVersion)
        if (-not $remoteForge) {
            Write-Host "     -> Не удалось получить forge.json." -ForegroundColor Red
            $skippedCount++
            continue
        }
        if (-not $downloader.DownloadFiles($resolvedTag, $remoteForge, $reqVersion)) {
            Write-Host "     -> Не удалось скачать файлы." -ForegroundColor Red
            $skippedCount++
            continue
        }
        $downloader.UpdatePackagesJson($remoteForge, $reqVersion, $reqSha, $spec, "forge")
        $installedCount++
        Write-Host "     -> Успешно установлено $tagName [$reqVersion]" -ForegroundColor Yellow
    }
    $packagesDir = Split-Path $Ctx.PackagesJsonPath -Parent
    if (-not (Test-Path $packagesDir)) {
        New-Item -ItemType Directory -Path $packagesDir -Force | Out-Null
    }
    if ($installedCount -gt 0 -or $skippedCount -gt 0 -or -not (Test-Path $Ctx.PackagesJsonPath)) {
        $pkgMgr = [ForgeJsonManager]::new($Ctx.PackagesJsonPath)
        $pkgMgr.Data = $downloader.PackagesData
        $pkgMgr.Save()
        Write-Host "  -> packages.json updated." -ForegroundColor DarkGray
    }
    # forge.json не сохраняется
    $xdbMgr = [XdbManager]::new($Ctx.XdbPath)
    $xdbMgr.ApplyForgeChanges($forgeMgr.Data, $downloader.PackagesData)
    $xdbMgr.Save()
    Write-Host "  -> AddonDesc.(UIAddon).xdb updated." -ForegroundColor DarkGray
    Write-Host "Установка завершена. Установлено: $installedCount, Пропущено: $skippedCount" -ForegroundColor DarkGray
}
function Require-Package {
    param([string]$TargetTag, [ForgeContext]$Ctx)
    $forgeMgr = [ForgeJsonManager]::new($Ctx.ForgeJsonPath)
    $downloader = [PackageDownloader]::new($Ctx.PackagesJsonPath, $forgeMgr)
    Sync-LockApiVersion -Downloader $downloader -GameInstallPath $Ctx.GameInstallPath
    $downloader.ResolveTrueCasing($TargetTag)
    $tag = "$($downloader.ResolvedOwner)/$($downloader.ResolvedRepo)"
    $existingPkg = $downloader.FindPackage($tag)
    if ($null -ne $existingPkg) {
        Write-Host "  Пакет $tag уже подключен (версия $($existingPkg.version))." -ForegroundColor Yellow
        Write-Host "    Для обновления: update $tag" -ForegroundColor Gray
        return
    }
    Write-Host "Connection: $tag" -ForegroundColor DarkGray
    $latestTag = $downloader.ResolveVersion($tag, '*')
    if (-not $latestTag) {
        Write-Host "  -> Подходящих тегов не найдено." -ForegroundColor Red
        return
    }
    $latestSha = $downloader.Api.GetTagSha($downloader.ResolvedOwner, $downloader.ResolvedRepo, $latestTag)
    if (-not $latestSha) { return }
    $remoteForge = $downloader.DownloadRemoteForge($tag, $latestTag)
    if (-not $remoteForge) { return }
    if (-not $downloader.DownloadFiles($tag, $remoteForge, $latestTag)) {
        Write-Host "  -> Не удалось скачать файлы." -ForegroundColor Red
        return
    }
    # Декларация совместимости от текущей версии
    $constraint = "^$($latestTag.TrimStart('v'))"
    $downloader.UpdatePackagesJson($remoteForge, $latestTag, $latestSha, $constraint, "forge")
    $pkgMgr = [ForgeJsonManager]::new($Ctx.PackagesJsonPath)
    $pkgMgr.Data = $downloader.PackagesData
    $pkgMgr.Save()
    Write-Host "  -> packages.json updated." -ForegroundColor DarkGray
    $forgeMgr.UpdateRequire($tag, $constraint)
    $forgeMgr.Save()
    Write-Host "  -> forge.json updated." -ForegroundColor DarkGray
    $xdbMgr = [XdbManager]::new($Ctx.XdbPath)
    $xdbMgr.ApplyForgeChanges($forgeMgr.Data, $downloader.PackagesData)
    $xdbMgr.Save()
    Write-Host "  -> AddonDesc.(UIAddon).xdb updated." -ForegroundColor DarkGray
    Write-Log "Success" "$tag [$latestTag] required ($constraint)." "Green" "Gray"
}
function Remove-Package {
    param([string]$TargetTag, [ForgeContext]$Ctx)
    $forgeMgr = [ForgeJsonManager]::new($Ctx.ForgeJsonPath)
    $downloader = [PackageDownloader]::new($Ctx.PackagesJsonPath, $forgeMgr)
    $downloader.ResolveTrueCasing($TargetTag)
    $tag = "$($downloader.ResolvedOwner)/$($downloader.ResolvedRepo)"
    Write-Log "Remove" $tag "DarkYellow" "Gray"
    $foundPkg = $downloader.FindPackage($tag)
    if (-not $foundPkg) {
        Write-Host "Пакет $tag не найден в packages.json" -ForegroundColor Red
        return
    }
    Remove-PackageFiles -Ctx $Ctx -Owner $downloader.ResolvedOwner -Repo $downloader.ResolvedRepo -Package $foundPkg
    $downloader.RemoveFromPackagesJson($tag)
    $pkgMgr = [ForgeJsonManager]::new($Ctx.PackagesJsonPath)
    $pkgMgr.Data = $downloader.PackagesData
    $pkgMgr.Save()
    Write-Host "  -> packages.json clear." -ForegroundColor DarkGray
    $forgeMgr.RemoveRequire($tag)
    $forgeMgr.Save()
    Write-Host "  -> forge.json clear." -ForegroundColor DarkGray
    $xdbMgr = [XdbManager]::new($Ctx.XdbPath)
    $xdbMgr.ApplyForgeChanges($forgeMgr.Data, $downloader.PackagesData)
    $xdbMgr.Save()
    Write-Host "  -> AddonDesc.(UIAddon).xdb updated." -ForegroundColor DarkGray
    Write-Log "Success" "$tag removed." "Green" "Gray"
}
function Update-SinglePackage {
    param([string]$TargetTag, [ForgeContext]$Ctx)
    $forgeMgr = [ForgeJsonManager]::new($Ctx.ForgeJsonPath)
    $downloader = [PackageDownloader]::new($Ctx.PackagesJsonPath, $forgeMgr)
    $downloader.ResolveTrueCasing($TargetTag)
    $tag = "$($downloader.ResolvedOwner)/$($downloader.ResolvedRepo)"
    Write-Log "Update" $tag "Green" "Gray"
    $foundPkg = $downloader.FindPackage($tag)
    if (-not $foundPkg) {
        Write-Host "  -> Пакет не найден. Подключите через require $tag" -ForegroundColor Red
        return
    }
    
    $specs = [System.Collections.Generic.List[string]]::new()
    if ($forgeMgr.Data -and $forgeMgr.Data.require) {
        $requireProp = $forgeMgr.Data.require.PSObject.Properties[$tag]
        if ($requireProp) { $specs.Add([string]$requireProp.Value) }
    }
    foreach ($s in @($foundPkg.constraints)) {
        if ($s -and $specs -notcontains [string]$s) { $specs.Add([string]$s) }
    }
    if ($specs.Count -eq 0) { $specs.Add('*') }
    foreach ($s in $specs) {
        if ([ForgeConstraint]::IsExact($s)) {
            Write-Host "  -> Version locked at $s, update skipped." -ForegroundColor Yellow
            return
        }
    }
    $parts = $tag -split '/'
    $tags = $downloader.GetTagsCached($parts[0], $parts[1])
    $targetTag = [ForgeConstraint]::SelectCompatible($tags, [string[]]$specs.ToArray())
    if (-not $targetTag) {
        Write-Host "  -> Подходящая версия не найдена." -ForegroundColor Red
        return
    }
    $targetSha = $downloader.Api.GetTagSha($parts[0], $parts[1], $targetTag)
    if (-not $targetSha) { return }
    $targetAssetId = $downloader.GetManifestAssetId($tag, $targetTag)
    if ($downloader.IsPackageCurrent($foundPkg, $targetTag, $targetSha, $targetAssetId)) {
        Write-Host "  -> Последняя подходящая версия уже установлена." -ForegroundColor Yellow
        return
    }
    $remoteForge = $downloader.DownloadRemoteForge($tag, $targetTag)
    if (-not $remoteForge) { return }
    Remove-PackageFiles -Ctx $Ctx -Owner $downloader.ResolvedOwner -Repo $downloader.ResolvedRepo -Package $foundPkg
    $downloader.DownloadFiles($tag, $remoteForge, $targetTag)
    # Прежние ограничения и родители сохраняются слиянием внутри UpdatePackagesJson
    $requiredBy = 'forge'
    if (@($foundPkg.requiredBy) -notcontains 'forge' -and @($foundPkg.requiredBy).Count -gt 0) {
        $requiredBy = [string]@($foundPkg.requiredBy)[0]
    }
    $downloader.UpdatePackagesJson($remoteForge, $targetTag, $targetSha, [string]$specs[0], $requiredBy)
    $pkgMgr = [ForgeJsonManager]::new($Ctx.PackagesJsonPath)
    $pkgMgr.Data = $downloader.PackagesData
    $pkgMgr.Save()
    Write-Host "  -> packages.json updated." -ForegroundColor DarkGray
    # forge.json не сохраняется. обновление затрагивает только лок
    $xdbMgr = [XdbManager]::new($Ctx.XdbPath)
    $xdbMgr.ApplyForgeChanges($forgeMgr.Data, $downloader.PackagesData)
    $xdbMgr.Save()
    Write-Host "  -> AddonDesc.(UIAddon).xdb updated." -ForegroundColor DarkGray
    Write-Log "Success" "$tag updated to ${targetTag}." "Green" "Gray"
}
function Update-AllPackages {
    param([ForgeContext]$Ctx)
    Write-Host "Обновление всех пакетов..." -ForegroundColor Yellow
    $forgeMgr = [ForgeJsonManager]::new($Ctx.ForgeJsonPath)
    $tempDownloader = [PackageDownloader]::new($Ctx.PackagesJsonPath, $forgeMgr)
    if (-not $tempDownloader.PackagesData -or -not $tempDownloader.PackagesData.packages) {
        Write-Host "Пакеты не найдены в packages.json." -ForegroundColor Yellow
        return
    }
    $all = @($tempDownloader.PackagesData.packages)
    # Прямые зависимости первыми, вложенные подтягиваются рекурсией
    $roots = @($all | Where-Object { -not $_.requiredBy -or @($_.requiredBy) -contains 'forge' })
    $rest  = @($all | Where-Object { $_.requiredBy -and @($_.requiredBy) -notcontains 'forge' })
    $updatedCount = 0
    foreach ($pkg in ($roots + $rest)) {
        if ([string]::IsNullOrWhiteSpace($pkg.tag)) { continue }
        Update-SinglePackage -TargetTag $pkg.tag -Ctx $Ctx
        $updatedCount++
    }
    Write-Host "Обновление завершено. Обработано пакетов: $updatedCount" -ForegroundColor DarkGray
}

function Show-PackageList {
    param([ForgeContext]$Ctx)
    if (-not (Test-Path $Ctx.PackagesJsonPath)) {
        Write-Host "Пакеты не установлены." -ForegroundColor Yellow
        return
    }
    try {
        $pkgJson = Get-Content $Ctx.PackagesJsonPath -Raw -Encoding UTF8 | ConvertFrom-Json
        if (-not $pkgJson.packages -or $pkgJson.packages.Count -eq 0) {
            Write-Host "Список пакетов пуст." -ForegroundColor Yellow
            return
        }
        $packages = @($pkgJson.packages)
        $header = "{0,-40} | {1,-15} | {2}" -f "Tag", "Version", "Required By"
        Write-Host ""
        Write-Host $header -ForegroundColor DarkGray
        Write-Host ("-" * $header.Length) -ForegroundColor DarkGray
        foreach ($pkg in $packages) {
            if (-not $pkg.tag) { continue }
            $tag = [string]$pkg.tag
            $version = if ($pkg.version) { [string]$pkg.version } else { "unknown" }
            $requiredBy = if ($pkg.requiredBy) { ($pkg.requiredBy -join ", ") } else { "forge" }
            $line = "{0,-40} | {1,-15} | {2}" -f $tag, $version, $requiredBy
            Write-Host $line
        }
        Write-Host ""
        Write-Host "Всего пакетов: $($packages.Count)" -ForegroundColor DarkGray
    } catch {
        Write-Host "Ошибка чтения packages.json: $($_.Exception.Message)" -ForegroundColor Red
    }
}