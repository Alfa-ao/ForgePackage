# =============================================
# Functions/Update.ps1
# =============================================
function Invoke-ScriptUpdate {
    param(
        [ForgeConfig]$Config,
        [GithubApi]$Api
    )
    Write-Host "Проверка обновлений..." -ForegroundColor DarkGray
    try {
        $response   = $Api.GetLatestRelease($Config.RepoOwner, $Config.RepoName)
        $latestTag  = [string]$response.tag_name
        $releaseUrl = $response.html_url
        $latest  = [ForgeVersion]::Parse($latestTag)
        $current = [ForgeVersion]::Parse($Config.AppVersion)
        if ($null -eq $latest) {
            Write-Host "Тег релиза '$latestTag' не разобран как версия." -ForegroundColor DarkGray
            return
        }
        if ($null -eq $current -or $latest.CompareTo($current) -gt 0) {
            Write-Host "Доступна новая версия: $latestTag" -ForegroundColor Yellow
            Write-Host "Ссылка на релиз: $releaseUrl" -ForegroundColor Cyan
        } else {
            Write-Host "Установлена актуальная версия." -ForegroundColor DarkGreen
        }
    } catch {
        Write-Host "Ошибка:" -ForegroundColor Red
        Write-Host $_.Exception.Message -ForegroundColor Red
    }
}