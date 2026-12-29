# =============================================
# Classes/PackageDownloader.ps1
# =============================================
class PackageDownloader {
    [GithubApi]$Api
    [string]$PackagesJsonPath
    [PSCustomObject]$PackagesData
    [string]$ResolvedOwner
    [string]$ResolvedRepo
    [hashtable]$ForgeCache
    [hashtable]$TagsCache
    [hashtable]$ReleaseCache
    [hashtable]$Constraints
    [ForgeJsonManager]$MainForgeManager
    PackageDownloader([string]$packagesJsonPath, [ForgeJsonManager]$mainForgeManager) {
        $this.PackagesJsonPath = $packagesJsonPath
        $this.MainForgeManager = $mainForgeManager
        $this.Api = [GithubApi]::new()
        $this.ForgeCache = @{}
        $this.TagsCache = @{}
        $this.ReleaseCache = @{}
        $this.Constraints = @{}
        if (Test-Path $packagesJsonPath) {
            $raw = Get-Content $packagesJsonPath -Raw -Encoding UTF8 | ConvertFrom-Json
            if ($raw.PSObject.Properties['api']) { $raw.PSObject.Properties.Remove('api') }
            if ($null -ne $raw.packages -and $raw.packages -isnot [array]) {
                $raw.packages = [array]$raw.packages
            }
            foreach ($pkg in @($raw.packages)) {
                if ($pkg -and $pkg.PSObject.Properties['forgeVersion']) {
                    $pkg.PSObject.Properties.Remove('forgeVersion')
                }
            }
            $this.PackagesData = $raw
        }
    }
    [void]ResolveTrueCasing([string]$packageName) {
        $parts = $packageName -split '/'
        $owner = $parts[0]
        $repo  = $parts[1]
        try {
            $repoInfo = $this.Api.GetRepositoryInfo($owner, $repo)
            $this.ResolvedOwner = $repoInfo.owner.login
            $this.ResolvedRepo  = $repoInfo.name
        } catch {
            $this.ResolvedOwner = $owner
            $this.ResolvedRepo  = $repo
        }
    }
    [PSCustomObject]FindPackage([string]$tag) {
        if (-not $this.PackagesData -or -not $this.PackagesData.packages) { return $null }
        $list = @($this.PackagesData.packages)
        $targetTag = $tag.Trim().ToLower()
        foreach ($item in $list) {
            if ($null -eq $item.tag) { continue }
            if ($item.tag.ToString().Trim().ToLower() -eq $targetTag) { return $item }
        }
        return $null
    }
    # Кэш тегов на сессию, один запрос на репозиторий
    [string[]]GetTagsCached([string]$owner, [string]$repo) {
        $key = "$owner/$repo".ToLower()
        if (-not $this.TagsCache.ContainsKey($key)) {
            $this.TagsCache[$key] = $this.Api.GetTags($owner, $repo)
        }
        return [string[]]$this.TagsCache[$key]
    }
    # Кэш релизов на сессию
    [PSCustomObject]GetReleaseCached([string]$owner, [string]$repo, [string]$tag) {
        $key = "$owner/$repo@$tag".ToLower()
        if (-not $this.ReleaseCache.ContainsKey($key)) {
            $this.ReleaseCache[$key] = $this.Api.GetReleaseByTag($owner, $repo, $tag)
        }
        return $this.ReleaseCache[$key]
    }
    # Ассет forge.json у релиза
    [PSCustomObject]GetManifestAsset([string]$packageName, [string]$tag) {
        $parts = $packageName -split '/'
        $release = $this.GetReleaseCached($parts[0], $parts[1], $tag)
        if (-not $release -or -not $release.assets) { return $null }
        return (@($release.assets) | Where-Object { $_.name -eq 'forge.json' } | Select-Object -First 1)
    }
    [string]GetManifestAssetId([string]$packageName, [string]$tag) {
        $asset = $this.GetManifestAsset($packageName, $tag)
        if (-not $asset) { return $null }
        return [string]$asset.id
    }
    # Проверка актуальности записи лока
    [bool]IsPackageCurrent([PSCustomObject]$entry, [string]$version, [string]$sha, [string]$assetId) {
        if (-not $entry) { return $false }
        if (([string]$entry.version).Trim() -ne $version.Trim()) { return $false }
        if ([string]$entry.sha -ne [string]$sha) { return $false }
        $lockedAsset = $null
        if ($entry.PSObject.Properties['assetId']) { $lockedAsset = [string]$entry.assetId }
        if ($lockedAsset -ne $assetId) { return $false }
        return $true
    }
    [void]AddConstraint([string]$tag, [string]$spec) {
        $key = $tag.ToLower()
        if (-not $this.Constraints.ContainsKey($key)) {
            $this.Constraints[$key] = [System.Collections.Generic.List[string]]::new()
        }
        if ($this.Constraints[$key] -notcontains $spec) {
            $this.Constraints[$key].Add($spec)
        }
    }
    [string[]]GetConstraints([string]$tag) {
        $key = $tag.ToLower()
        if (-not $this.Constraints.ContainsKey($key)) { return [string[]]@() }
        return [string[]]@($this.Constraints[$key])
    }
    # Максимальный тег под все накопленные ограничения пакета
    [string]ResolveVersion([string]$packageName, [string]$spec) {
        $parts = $packageName -split '/'
        $tags = $this.GetTagsCached($parts[0], $parts[1])
        if ($tags.Count -eq 0) { return $null }
        $this.AddConstraint($packageName, $spec)
        $specs = $this.GetConstraints($packageName)
        return [ForgeConstraint]::SelectCompatible($tags, $specs)
    }
    # Дописывание ограничения и родителя в существующую запись лока
    [void]AddPackageMeta([string]$tag, [string]$constraint, [string]$requiredBy) {
        $entry = $this.FindPackage($tag)
        if (-not $entry) { return }
        $specs = [System.Collections.Generic.List[string]]::new()
        foreach ($s in @($entry.constraints)) { if ($s -and $specs -notcontains $s) { $specs.Add($s) } }
        if ($constraint -and $specs -notcontains $constraint) { $specs.Add($constraint) }
        $parents = [System.Collections.Generic.List[string]]::new()
        foreach ($p in @($entry.requiredBy)) { if ($p -and $parents -notcontains $p) { $parents.Add($p) } }
        if ($requiredBy -and $parents -notcontains $requiredBy) { $parents.Add($requiredBy) }
        $entry | Add-Member -NotePropertyName "constraints" -NotePropertyValue ([string[]]$specs.ToArray()) -Force
        $entry | Add-Member -NotePropertyName "requiredBy" -NotePropertyValue ([string[]]$parents.ToArray()) -Force
    }
    # Манифест библиотеки читается из ассета релиза, дерево по тегу не используется
    [PSCustomObject]DownloadRemoteForge([string]$packageName, [string]$tag) {
        $cacheKey = "$packageName@$tag".ToLower()
        if ($this.ForgeCache.ContainsKey($cacheKey)) { return $this.ForgeCache[$cacheKey] }
        $parts = $packageName -split '/'
        $owner = $parts[0]
        $repo  = $parts[1]
        $asset = $this.GetManifestAsset($packageName, $tag)
        if (-not $asset) {
            Write-Host "  -> forge.json не прикреплен к релизу '$tag' ($owner/$repo)." -ForegroundColor Red
            return $null
        }
        $content = $this.Api.DownloadAssetJson($asset)
        if ($content) {
            $content | Add-Member -NotePropertyName "_owner" -NotePropertyValue $owner -Force
            $content | Add-Member -NotePropertyName "_repo"  -NotePropertyValue $repo  -Force
            $content | Add-Member -NotePropertyName "_assetId" -NotePropertyValue ([string]$asset.id) -Force
            $this.ForgeCache[$cacheKey] = $content
        }
        return $content
    }
    
    [string]DownloadFiles([string]$packageName, [PSCustomObject]$remoteForge, [string]$tag) {
        $parts = $packageName -split '/'
        $owner = $parts[0]
        $repo  = $parts[1]
        $branchOrTag = if ([string]::IsNullOrWhiteSpace($tag)) { "main" } else { $tag }
        
        # Перечень файлов из forge.downloads с раскрытием масок
        $filesToDownload = [System.Collections.ArrayList]::new()
        foreach ($file in $this.ExpandDownloads($packageName, $remoteForge, $tag)) {
            if ($file -match '^/?Mods/SampleCommon') { continue }
            [void]$filesToDownload.Add($file)
        }
        
        $remoteName = $remoteForge.name
        $dirName = if (-not [string]::IsNullOrWhiteSpace($remoteName)) { $remoteName } else { $repo }
        $packagesDir = Split-Path $this.PackagesJsonPath -Parent
        $targetDir   = Join-Path $packagesDir "$owner\$dirName"
        if (-not (Test-Path $targetDir)) {
            New-Item -ItemType Directory -Path $targetDir -Force | Out-Null
        }
        
        foreach ($file in $filesToDownload) {
            if ([string]::IsNullOrWhiteSpace($file)) { continue }
            $localPath = Join-Path $targetDir $file
            $localDir  = Split-Path $localPath -Parent
            if (-not (Test-Path $localDir)) {
                New-Item -ItemType Directory -Path $localDir -Force | Out-Null
            }
            try {
                $this.Api.DownloadFile($owner, $repo, $branchOrTag, $file, $localPath)
                Write-Host "  -> Download: $file" -ForegroundColor DarkGray
            } catch {
                Write-Host "  -> Не удалось скачать: $file" -ForegroundColor Red
            }
        }
        
        if ($remoteForge.require) {
            foreach ($reqProp in $remoteForge.require.PSObject.Properties) {
                $reqTag  = $reqProp.Name
                $reqSpec = [string]$reqProp.Value
                if ($reqTag -in @('api', 'useCommonScripts')) { continue }
                if ($reqTag -notmatch "^[^/]+/[^/]+$") { continue }
                Write-Host "  -> Found nested dependency: $reqTag [$reqSpec]" -ForegroundColor DarkYellow
                $reqVersion = $this.ResolveVersion($reqTag, $reqSpec)
                if (-not $reqVersion) {
                    Write-Host "     -> Нет тега под ограничение $reqSpec для $reqTag." -ForegroundColor Red
                    continue
                }
                $reqParts = $reqTag -split '/'
                $reqSha = $this.Api.GetTagSha($reqParts[0], $reqParts[1], $reqVersion)
                $reqAssetId = $this.GetManifestAssetId($reqTag, $reqVersion)
                $existingNestedPkg = $this.FindPackage($reqTag)
                if ($this.IsPackageCurrent($existingNestedPkg, $reqVersion, $reqSha, $reqAssetId)) {
                    Write-Host "     -> Dependency already installed (SHA match)." -ForegroundColor DarkGray
                    $this.AddPackageMeta($reqTag, $reqSpec, $packageName)
                    continue
                }
                $nestedForge = $this.DownloadRemoteForge($reqTag, $reqVersion)
                if (-not $nestedForge) {
                    Write-Host "     -> Failed to fetch nested dependency forge.json." -ForegroundColor Red
                    continue
                }
                $this.DownloadFiles($reqTag, $nestedForge, $reqVersion)
                $this.UpdatePackagesJson($nestedForge, $reqVersion, $reqSha, $reqSpec, $packageName)
            }
        }
        
        $remoteForge | Add-Member -NotePropertyName "installedFiles" -NotePropertyValue ([string[]]$filesToDownload.ToArray()) -Force
        
        return "Packages/$owner/$dirName".Replace('\', '/')
    }
    
    [void]UpdatePackagesJson([PSCustomObject]$remoteForge, [string]$newVersion, [string]$sha, [string]$constraint, [string]$requiredBy) {
        $tagValue = $null
        if ($remoteForge.PSObject.Properties['_owner'] -and $remoteForge.PSObject.Properties['_repo']) {
            $tagValue = "$($remoteForge._owner)/$($remoteForge._repo)"
        } elseif ($remoteForge.PSObject.Properties['tag']) {
            $tagValue = [string]$remoteForge.tag
        }
        if ([string]::IsNullOrWhiteSpace($tagValue)) { return }
        $assetId = $null
        if ($remoteForge.PSObject.Properties['_assetId']) { $assetId = [string]$remoteForge._assetId }
        elseif ($remoteForge.PSObject.Properties['assetId']) { $assetId = [string]$remoteForge.assetId }
        
        $specs = [System.Collections.Generic.List[string]]::new()
        $parents = [System.Collections.Generic.List[string]]::new()
        
        $existingEntry = $this.FindPackage($tagValue)
        if ($existingEntry) {
            foreach ($s in @($existingEntry.constraints)) { if ($s -and $specs -notcontains $s) { $specs.Add($s) } }
            foreach ($p in @($existingEntry.requiredBy)) { if ($p -and $parents -notcontains $p) { $parents.Add($p) } }
        }
        if ($constraint -and $specs -notcontains $constraint) { $specs.Add($constraint) }
        if ($requiredBy -and $parents -notcontains $requiredBy) { $parents.Add($requiredBy) }
        if ($remoteForge.PSObject.Properties['forgeVersion']) { $remoteForge.PSObject.Properties.Remove('forgeVersion') }
        if ($remoteForge.PSObject.Properties['_owner']) { $remoteForge.PSObject.Properties.Remove('_owner') }
        if ($remoteForge.PSObject.Properties['_repo'])  { $remoteForge.PSObject.Properties.Remove('_repo') }
        if ($remoteForge.PSObject.Properties['_assetId']) { $remoteForge.PSObject.Properties.Remove('_assetId') }
        if ($remoteForge.PSObject.Properties['tag']) { $remoteForge.tag = $tagValue }
        else { $remoteForge | Add-Member -NotePropertyName "tag" -NotePropertyValue $tagValue -Force }
        if ($remoteForge.PSObject.Properties['version']) { $remoteForge.version = $newVersion }
        else { $remoteForge | Add-Member -NotePropertyName "version" -NotePropertyValue $newVersion -Force }
        if ($remoteForge.PSObject.Properties['sha']) { $remoteForge.sha = $sha }
        else { $remoteForge | Add-Member -NotePropertyName "sha" -NotePropertyValue $sha -Force }
        if ($remoteForge.PSObject.Properties['type']) { $remoteForge.type = "Library" }
        else { $remoteForge | Add-Member -NotePropertyName "type" -NotePropertyValue "Library" -Force }
        if ($assetId) {
            $remoteForge | Add-Member -NotePropertyName "assetId" -NotePropertyValue $assetId -Force
        }
        $remoteForge | Add-Member -NotePropertyName "constraints" -NotePropertyValue ([string[]]$specs.ToArray()) -Force
        $remoteForge | Add-Member -NotePropertyName "requiredBy" -NotePropertyValue ([string[]]$parents.ToArray()) -Force
        if (-not $this.PackagesData) {
            $this.PackagesData = [PSCustomObject]@{ version = "v2"; packages = [array]@() }
        }
        if (-not ($this.PackagesData.PSObject.Properties.Name -contains 'packages')) {
            $this.PackagesData | Add-Member -NotePropertyName "packages" -NotePropertyValue ([array]@()) -Force
        }
        $list = [System.Collections.ArrayList]::new()
        $current = $this.PackagesData.packages
        if ($null -ne $current) { [void]$list.AddRange([object[]]@($current)) }
        $foundIndex = -1
        for ($i = 0; $i -lt $list.Count; $i++) {
            $currentTag = $list[$i].tag
            if ($null -ne $currentTag -and $currentTag.ToString().Trim().ToLower() -eq $tagValue.ToLower()) {
                $foundIndex = $i
                break
            }
        }
        if ($foundIndex -ge 0) { $list[$foundIndex] = $remoteForge }
        else { [void]$list.Add($remoteForge) }
        $this.PackagesData.packages = [array]$list.ToArray()
    }
    [void]RemoveFromPackagesJson([string]$tag) {
        if (-not $this.PackagesData -or -not $this.PackagesData.packages) { return }
        $list = [System.Collections.ArrayList]::new()
        [void]$list.AddRange([object[]]@($this.PackagesData.packages))
        $targetTag = $tag.Trim().ToLower()
        for ($i = $list.Count - 1; $i -ge 0; $i--) {
            $currentTag = $list[$i].tag
            if ($null -ne $currentTag -and $currentTag.ToString().Trim().ToLower() -eq $targetTag) {
                $list.RemoveAt($i)
            }
        }
        $this.PackagesData.packages = [array]$list.ToArray()
    }
    
    # Раскрытие масок из forge.downloads в реальные пути файлов
    [string[]]ExpandDownloads([string]$packageName, [PSCustomObject]$remoteForge, [string]$tag) {
        Write-Host "    [debug] ExpandDownloads: pkg=$packageName tag=$tag" -ForegroundColor DarkGray
        $result = [System.Collections.Generic.List[string]]::new()
        if (-not $remoteForge -or -not $remoteForge.forge -or -not $remoteForge.forge.downloads) {
            Write-Host "    [debug] forge.downloads отсутствует" -ForegroundColor DarkGray
            return [string[]]@()
        }
        $parts = $packageName -split '/'
        $tree = $this.Api.GetTreeCached($parts[0], $parts[1], $tag)
        $downloads = @($remoteForge.forge.downloads)
        foreach ($pattern in $downloads) {
            $p = [string]$pattern
            if ([string]::IsNullOrWhiteSpace($p)) { continue }
            $p = $p.Replace('\', '/').TrimStart('/')
            # Точный путь без маски
            if ($p -notmatch '\*') {
                if ($tree -contains $p) {
                    if ($result -notcontains $p) { $result.Add($p) }
                } else {
                    Write-Host "  -> Файл не найден: $p" -ForegroundColor Red
                }
                continue
            }
            
            $lastSlash = $p.LastIndexOf('/')
            $dir = if ($lastSlash -ge 0) { $p.Substring(0, $lastSlash) } else { "" }
            $filePattern = if ($lastSlash -ge 0) { $p.Substring($lastSlash + 1) } else { $p }
            $regex = '^' + [regex]::Escape($filePattern).Replace('\*', '.*') + '$'
            Write-Host "    [debug] маска: dir='$dir' pattern='$filePattern' regex=$regex" -ForegroundColor DarkGray
            $matched = 0
            foreach ($path in $tree) {
                if ($dir -and -not $path.StartsWith("$dir/", [System.StringComparison]::OrdinalIgnoreCase)) { continue }
                $fileName = if ($dir) { $path.Substring($dir.Length + 1) } else { $path }
                if ($fileName -match $regex) {
                    if ($result -notcontains $path) { $result.Add($path) }
                    $matched++
                }
            }
            Write-Host "    [debug] маска '$p' дала совпадений: $matched" -ForegroundColor DarkGray
        }
        $sorted = [string[]]@($result | Sort-Object)
        return $sorted
    }
}