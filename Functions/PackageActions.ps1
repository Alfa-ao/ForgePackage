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

    foreach ($file in (Get-PackageFilePaths -PackageData $Package)) {
        $filePath = Join-Path $localDir $file
        if (Test-Path $filePath) {
            Remove-Item -LiteralPath $filePath -Force -ErrorAction SilentlyContinue
            Write-Host "  -> Removed file: $file" -ForegroundColor DarkGray
        }
    }

    Get-ChildItem -LiteralPath $localDir -Directory -Recurse -Force -ErrorAction SilentlyContinue |
        Sort-Object { $_.FullName.Length } -Descending |
        ForEach-Object {
            $items = Get-ChildItem -LiteralPath $_.FullName -Force -ErrorAction SilentlyContinue
            if ($null -eq $items -or $items.Count -eq 0) {
                Remove-Item -LiteralPath $_.FullName -Force -ErrorAction SilentlyContinue
            }
        }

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
        Write-Host "  -> Папка $relPath содержит посторонние файлы, не удалена." -ForegroundColor Yellow
    }
}

function Install-PackageDependencies {
    param([ForgeContext]$Ctx, [ForgeConfig]$Config)

    $forgeMgr = [ForgeJsonManager]::new($Ctx.ForgeJsonPath)
    Sync-ForgeApiVersion -ForgeMgr $forgeMgr -GameInstallPath $Ctx.GameInstallPath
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

    $installedCount = 0
    $skippedCount   = 0

    foreach ($prop in $requireNode.PSObject.Properties) {
        $tagName    = $prop.Name
        $reqVersion = $prop.Value
        if ($tagName -in @('api', 'useCommonScripts')) { continue }
        if ($tagName -notmatch "^[^/]+/[^/]+$") {
            Write-Host "  -> Некорректный формат тега (ожидается Owner/Repo): $tagName" -ForegroundColor Yellow
            $skippedCount++
            continue
        }

        Write-Host "  -> Check: $tagName [$reqVersion]" -ForegroundColor DarkGray
        $downloader.ResolveTrueCasing($tagName)
        $resolvedTag = "$($downloader.ResolvedOwner)/$($downloader.ResolvedRepo)"
        $reqSha      = $downloader.Api.GetTagSha($downloader.ResolvedOwner, $downloader.ResolvedRepo, $reqVersion)
        $existingPkg = $downloader.FindPackage($resolvedTag)

        if ($existingPkg -and
            $existingPkg.version.ToString().Trim() -eq $reqVersion.ToString().Trim() -and
            $existingPkg.sha -eq $reqSha) {
            Write-Host "     -> Уже установлен (версия и SHA совпадают)." -ForegroundColor DarkGray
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

        $downloader.UpdatePackagesJson($remoteForge, $reqVersion, $reqSha)
        $forgeMgr.UpdateRequire($resolvedTag, $reqVersion)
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

    $forgeMgr.Save()
    Write-Host "  -> forge.json updated." -ForegroundColor DarkGray
    $xdbMgr = [XdbManager]::new($Ctx.XdbPath)
    $xdbMgr.ApplyForgeChanges($forgeMgr.Data, $downloader.PackagesData)
    $xdbMgr.Save()
    Write-Host "  -> AddonDesc.(UIAddon).xdb updated." -ForegroundColor DarkGray
    Write-Host "Установка завершена. Установлено: $installedCount, Пропущено: $skippedCount" -ForegroundColor DarkGray
}

function Require-Package {
    param([string]$TargetTag, [ForgeContext]$Ctx)

    $forgeMgr = [ForgeJsonManager]::new($Ctx.ForgeJsonPath)
    Sync-ForgeApiVersion -ForgeMgr $forgeMgr -GameInstallPath $Ctx.GameInstallPath
    $downloader = [PackageDownloader]::new($Ctx.PackagesJsonPath, $forgeMgr)
    $downloader.ResolveTrueCasing($TargetTag)
    $tag = "$($downloader.ResolvedOwner)/$($downloader.ResolvedRepo)"

    $existingPkg = $downloader.FindPackage($tag)
    if ($null -ne $existingPkg) {
        Write-Host "  Пакет $tag уже подключен (версия $($existingPkg.version))." -ForegroundColor Yellow
        Write-Host "    Для обновления используйте команду: update $tag" -ForegroundColor Gray
        return
    }

    Write-Host "Connection: $tag" -ForegroundColor DarkGray
    $latestTag = $downloader.GetLatestTag($tag)
    $latestSha = $downloader.Api.GetTagSha($downloader.ResolvedOwner, $downloader.ResolvedRepo, $latestTag)
    if (-not $latestTag -or -not $latestSha) { return }

    $remoteForge = $downloader.DownloadRemoteForge($tag, $latestTag)
    if (-not $remoteForge) { return }
    if (-not $downloader.DownloadFiles($tag, $remoteForge, $latestTag)) {
        Write-Host "  -> Не удалось скачать файлы." -ForegroundColor Red
        return
    }

    $downloader.UpdatePackagesJson($remoteForge, $latestTag, $latestSha)
    $pkgMgr = [ForgeJsonManager]::new($Ctx.PackagesJsonPath)
    $pkgMgr.Data = $downloader.PackagesData
    $pkgMgr.Save()
    Write-Host "  -> packages.json updated." -ForegroundColor DarkGray

    $forgeMgr.UpdateRequire($tag, $latestTag)
    $forgeMgr.Save()
    Write-Host "  -> forge.json updated." -ForegroundColor DarkGray

    $xdbMgr = [XdbManager]::new($Ctx.XdbPath)
    $xdbMgr.ApplyForgeChanges($forgeMgr.Data, $downloader.PackagesData)
    $xdbMgr.Save()
    Write-Host "  -> AddonDesc.(UIAddon).xdb updated." -ForegroundColor DarkGray
    Write-Log "Success" "$tag [$latestTag] required." "Green" "Gray"
}

function Remove-Package {
    param([string]$TargetTag, [ForgeContext]$Ctx)

    $forgeMgr = [ForgeJsonManager]::new($Ctx.ForgeJsonPath)
    Sync-ForgeApiVersion -ForgeMgr $forgeMgr -GameInstallPath $Ctx.GameInstallPath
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
    Sync-ForgeApiVersion -ForgeMgr $forgeMgr -GameInstallPath $Ctx.GameInstallPath
    $downloader = [PackageDownloader]::new($Ctx.PackagesJsonPath, $forgeMgr)
    $downloader.ResolveTrueCasing($TargetTag)
    $tag = "$($downloader.ResolvedOwner)/$($downloader.ResolvedRepo)"
    Write-Log "Update" $tag "Green" "Gray"

    $foundPkg = $downloader.FindPackage($tag)
    if (-not $foundPkg) {
        Write-Host "  -> Пакет не найден. Подключите через require $tag" -ForegroundColor Red
        return
    }

    $latestTag = $downloader.GetLatestTag($tag)
    $latestSha = $downloader.Api.GetTagSha($downloader.ResolvedOwner, $downloader.ResolvedRepo, $latestTag)
    if (-not $latestTag -or -not $latestSha) { return }
    if ($latestTag -eq $foundPkg.version.ToString().Trim() -and $foundPkg.sha -eq $latestSha) {
        Write-Host "  -> Последняя версия уже установлена." -ForegroundColor Yellow
        return
    }

    $remoteForge = $downloader.DownloadRemoteForge($tag, $latestTag)
    if (-not $remoteForge) { return }

    Remove-PackageFiles -Ctx $Ctx -Owner $downloader.ResolvedOwner -Repo $downloader.ResolvedRepo -Package $foundPkg

    $downloader.DownloadFiles($tag, $remoteForge, $latestTag)
    $downloader.UpdatePackagesJson($remoteForge, $latestTag, $latestSha)

    $pkgMgr = [ForgeJsonManager]::new($Ctx.PackagesJsonPath)
    $pkgMgr.Data = $downloader.PackagesData
    $pkgMgr.Save()
    Write-Host "  -> packages.json updated." -ForegroundColor DarkGray

    $forgeMgr.UpdateRequire($tag, $latestTag)
    $forgeMgr.Save()
    Write-Host "  -> forge.json updated." -ForegroundColor DarkGray

    $xdbMgr = [XdbManager]::new($Ctx.XdbPath)
    $xdbMgr.ApplyForgeChanges($forgeMgr.Data, $downloader.PackagesData)
    $xdbMgr.Save()
    Write-Host "  -> AddonDesc.(UIAddon).xdb updated." -ForegroundColor DarkGray
    Write-Log "Success" "$tag updated to ${latestTag}." "Green" "Gray"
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
    $updatedCount = 0
    foreach ($pkg in @($tempDownloader.PackagesData.packages)) {
        if ([string]::IsNullOrWhiteSpace($pkg.tag)) { continue }
        Update-SinglePackage -TargetTag $pkg.tag -Ctx $Ctx
        $updatedCount++
    }
    Write-Host "Обновление завершено. Обработано пакетов: $updatedCount" -ForegroundColor DarkGray
}