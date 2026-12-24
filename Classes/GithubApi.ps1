# =============================================
# Classes/GithubApi.ps1
# =============================================
class GithubApi {
    [hashtable]$Headers
    [hashtable]$TreeCache
    [string]$ApiBase = "https://api.github.com"
    [string]$RawBase = "https://raw.githubusercontent.com"
    GithubApi() {
        [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
        $this.TreeCache = @{}
        $this.Headers = @{
            "User-Agent" = "ForgePackage-PowerShell"
            "Accept"     = "application/vnd.github.v3+json"
        }
    }
    [string]GetTagSha([string]$owner, [string]$repo, [string]$tag) {
        $url = "$($this.ApiBase)/repos/$owner/$repo/git/refs/tags/$tag"
        try {
            $ref = Invoke-RestMethod -Uri $url -Headers $this.Headers -UseBasicParsing
            if ($ref -and $ref.object -and $ref.object.sha) {
                return $ref.object.sha
            }
        } catch {
            Write-Host "Не удалось получить SHA для тега '$tag' репозитория '$owner/$repo'." -ForegroundColor Red
        }
        return $null
    }
    [PSCustomObject]GetLatestRelease([string]$owner, [string]$repo) {
        $url = "$($this.ApiBase)/repos/$owner/$repo/releases/latest"
        return Invoke-RestMethod -Uri $url -Headers $this.Headers -UseBasicParsing
    }
    
    # Релиз по тегу
    [PSCustomObject]GetReleaseByTag([string]$owner, [string]$repo, [string]$tag) {
        $url = "$($this.ApiBase)/repos/$owner/$repo/releases/tags/$tag"
        try {
            return Invoke-RestMethod -Uri $url -Headers $this.Headers -UseBasicParsing
        } catch {
            Write-Host "Релиз с тегом '$tag' не найден в '$owner/$repo'." -ForegroundColor Red
            return $null
        }
    }
    
    # Чтение JSON из ассета релиза
    [PSCustomObject]DownloadAssetJson([PSCustomObject]$asset) {
        if (-not $asset -or -not $asset.url) { return $null }
        
        $assetHeaders = @{
            "User-Agent" = $this.Headers["User-Agent"]
            "Accept"     = "application/octet-stream"
        }
        
        try {
            $response = Invoke-WebRequest -Uri $asset.url -Headers $assetHeaders -UseBasicParsing -ErrorAction Stop
            $content = $response.Content
            if ($content -is [byte[]]) {
                $content = [System.Text.Encoding]::UTF8.GetString($content)
            }
            $content = $content.TrimStart([char]0xFEFF).Trim()
            if ([string]::IsNullOrWhiteSpace($content)) { return $null }
            return ($content | ConvertFrom-Json)
        } catch {
            Write-Host "Не удалось прочитать ассет '$($asset.name)'." -ForegroundColor Red
            return $null
        }
    }
    [PSCustomObject]GetRepositoryInfo([string]$owner, [string]$repo) {
        $url = "$($this.ApiBase)/repos/$owner/$repo"
        return Invoke-RestMethod -Uri $url -Headers $this.Headers -UseBasicParsing
    }
    [string[]]GetTags([string]$owner, [string]$repo) {
        Write-Host "    [debug] GetTags: owner=$owner repo=$repo" -ForegroundColor DarkGray
        $result = [System.Collections.Generic.List[string]]::new()
        $page = 1
        while ($true) {
            $url = "$($this.ApiBase)/repos/$owner/$repo/tags?per_page=100&page=$page"
            Write-Host "    [debug] GET $url" -ForegroundColor DarkGray
            try {
                $batch = Invoke-RestMethod -Uri $url -Headers $this.Headers -UseBasicParsing
            } catch {
                Write-Host "    [debug] Ошибка GetTags: $($_.Exception.Message)" -ForegroundColor Red
                if ($_.ErrorDetails.Message) {
                    Write-Host "    [debug] Детали ошибки: $($_.ErrorDetails.Message)" -ForegroundColor Red
                }
                break
            }
            $items = @($batch)
            if ($items.Count -eq 0) { break }
            foreach ($t in $items) { if ($t.name) { $result.Add([string]$t.name) } }
            if ($items.Count -lt 100) { break }
            $page++
        }
        return [string[]]$result.ToArray()
    }
    [PSCustomObject]GetRawJson([string]$owner, [string]$repo, [string]$ref, [string]$filePath) {
        $url = "$($this.RawBase)/$owner/$repo/$ref/$filePath"
        try {
            return Invoke-RestMethod -Uri $url -Headers $this.Headers -UseBasicParsing
        } catch {
            Write-Host "Файл $filePath отсутствует в репозитории по тегу $ref." -ForegroundColor Red
            return $null
        }
    }
    [void]DownloadFile([string]$owner, [string]$repo, [string]$ref, [string]$filePath, [string]$destinationPath) {
        $url = "$($this.RawBase)/$owner/$repo/$ref/$filePath"
        $localDir = Split-Path $destinationPath -Parent
        if (-not (Test-Path $localDir)) {
            New-Item -ItemType Directory -Path $localDir -Force | Out-Null
        }
        Invoke-WebRequest -Uri $url -OutFile $destinationPath -Headers $this.Headers -UseBasicParsing -ErrorAction Stop
    }
    
    # Полный список файлов репозитория по тегу для раскрытия масок
    [string[]]GetTreeCached([string]$owner, [string]$repo, [string]$ref) {
        $commitSha = $this.GetCommitSha($owner, $repo, $ref)
        if (-not $commitSha) {
            return [string[]]@()
        }
        $key = "$owner/$repo@$commitSha".ToLower()
        if ($this.TreeCache.ContainsKey($key)) {
            $cached = [string[]]$this.TreeCache[$key]
            Write-Host "    [debug] кэш hit, файлов: $($cached.Count)" -ForegroundColor DarkGray
            return $cached
        }
        $url = "$($this.ApiBase)/repos/$owner/$repo/git/trees/$commitSha`?recursive=1"
        Write-Host "    [debug] GET $url" -ForegroundColor DarkGray
        $result = [System.Collections.Generic.List[string]]::new()
        try {
            $tree = Invoke-RestMethod -Uri $url -Headers $this.Headers -UseBasicParsing
            if ($tree.tree) {
                $count = 0
                foreach ($item in @($tree.tree)) {
                    if ($item.type -eq 'blob' -and $item.path) {
                        $result.Add([string]$item.path)
                        $count++
                    }
                }
                Write-Host "    [debug] дерево получено, blob'ов: $count, truncated=$($tree.truncated)" -ForegroundColor DarkGray
            } else {
                Write-Host "    [debug] tree.tree отсутствует в ответе" -ForegroundColor DarkGray
            }
        } catch {
            Write-Host "    [debug] ошибка trees API: $($_.Exception.Message)" -ForegroundColor DarkGray
        }
        $this.TreeCache[$key] = [string[]]$result.ToArray()
        return [string[]]$this.TreeCache[$key]
    }
    
    # SHA коммита для любого ref
    [string]GetCommitSha([string]$owner, [string]$repo, [string]$ref) {
        Write-Host "    [debug] GetCommitSha: owner=$owner repo=$repo ref=$ref" -ForegroundColor DarkGray
        if ($ref -match '^[0-9a-f]{40}$') {
            Write-Host "    [debug] ref уже SHA, возвращаю как есть" -ForegroundColor DarkGray
            return $ref
        }
        
        $refUrl = "$($this.ApiBase)/repos/$owner/$repo/git/refs/tags/$ref"
        Write-Host "    [debug] GET $refUrl" -ForegroundColor DarkGray
        try {
            $refInfo = Invoke-RestMethod -Uri $refUrl -Headers $this.Headers -UseBasicParsing
            Write-Host "    [debug] refInfo получен" -ForegroundColor DarkGray
            if ($refInfo -and $refInfo.object) {
                $objType = $refInfo.object.type
                $objSha = $refInfo.object.sha
                Write-Host "    [debug] object.type=$objType object.sha=$objSha" -ForegroundColor DarkGray
                
                if ($objType -eq 'commit') {
                    Write-Host "    [debug] lightweight tag, SHA: $objSha" -ForegroundColor DarkGray
                    return $objSha
                }
                
                if ($objType -eq 'tag') {
                    $tagUrl = "$($this.ApiBase)/repos/$owner/$repo/git/tags/$objSha"
                    Write-Host "    [debug] annotated tag, GET $tagUrl" -ForegroundColor DarkGray
                    $tagObj = Invoke-RestMethod -Uri $tagUrl -Headers $this.Headers -UseBasicParsing
                    if ($tagObj -and $tagObj.object -and $tagObj.object.type -eq 'commit') {
                        Write-Host "    [debug] tag object.type=commit sha=$($tagObj.object.sha)" -ForegroundColor DarkGray
                        return $tagObj.object.sha
                    } else {
                        Write-Host "    [debug] tag object не commit или отсутствует" -ForegroundColor DarkGray
                    }
                }
            } else {
                Write-Host "    [debug] refInfo.object отсутствует" -ForegroundColor DarkGray
            }
        } catch {
            Write-Host "    [debug] error refs/tags: $($_.Exception.Message)" -ForegroundColor DarkGray
            $commitUrl = "$($this.ApiBase)/repos/$owner/$repo/commits/$ref"
            Write-Host "    [debug] fallback GET $commitUrl" -ForegroundColor DarkGray
            try {
                $commit = Invoke-RestMethod -Uri $commitUrl -Headers $this.Headers -UseBasicParsing
                if ($commit -and $commit.sha) {
                    Write-Host "    [debug] commits API вернул sha=$($commit.sha)" -ForegroundColor DarkGray
                    return $commit.sha
                }
            } catch {
                Write-Host "    [debug] error commits API: $($_.Exception.Message)" -ForegroundColor DarkGray
            }
        }
        Write-Host "    [debug] GetCommitSha вернул null" -ForegroundColor DarkGray
        return $null
    }
}