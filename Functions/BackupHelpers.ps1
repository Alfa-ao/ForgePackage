# =============================================
# Functions/BackupHelpers.ps1
# =============================================
function Backup-AndCleanPackages {
    param(
        [Parameter(Mandatory=$true)]
        [string]$PackagesPath
    )
    if (-not (Test-Path -Path $PackagesPath)) {
        Write-Host "Папка Packages не существует." -ForegroundColor DarkGray
        return
    }
    $addonRoot  = Split-Path -Path $PackagesPath -Parent
    $backupRoot = Join-Path -Path $addonRoot -ChildPath "Backups"
    if (-not (Test-Path -Path $backupRoot)) {
        New-Item -ItemType Directory -Path $backupRoot -Force | Out-Null
    }
    $timestamp  = Get-Date -Format "yyyyMMdd_HHmmss"
    $backupFile = Join-Path -Path $backupRoot -ChildPath "Packages_$timestamp.zip"
    try {
        Write-Host "  -> Создание резервной копии папки Packages..." -ForegroundColor DarkGray
        Compress-Archive -Path "$PackagesPath\*" -DestinationPath $backupFile -Force
        Write-Host "  -> Удаление оригинальной папки Packages..." -ForegroundColor DarkGray
        Remove-Item -Path $PackagesPath -Recurse -Force
        Write-Host "  -> Резервная копия успешно создана: $backupFile" -ForegroundColor DarkGray
    } catch {
        Write-Host "Не удалось создать резервную копию или удалить папку: $_" -ForegroundColor DarkGray
    }
}

function Backup-XdbFile {
    param([string]$AddonRoot)
    $xdbPath = Join-Path $AddonRoot "AddonDesc.(UIAddon).xdb"
    if (Test-Path $xdbPath) {
        $backupRoot = Join-Path -Path $AddonRoot -ChildPath "Backups"
        if (-not (Test-Path -Path $backupRoot)) {
            New-Item -ItemType Directory -Path $backupRoot -Force | Out-Null
        }
        $dateStr  = Get-Date -Format "yyyy-MM-dd_HH-mm-ss"
        $dumpName = "AddonDesc.(UIAddon).xdb_$dateStr.dump"
        $dumpPath = Join-Path $backupRoot $dumpName
        try {
            Copy-Item -Path $xdbPath -Destination $dumpPath -Force -ErrorAction Stop
            Write-Host "  -> $dumpName" -ForegroundColor DarkGray
        } catch {
            Write-Host "  -> Ошибка создания дампа XDB: $($_.Exception.Message)" -ForegroundColor DarkGray
        }
    } else {
        Write-Host "  -> Файл AddonDesc.(UIAddon).xdb не найден, дамп не создан." -ForegroundColor DarkGray
    }
}

# Перенос несовместимого forge.json в Backups
function Backup-ForgeJson {
    param([string]$AddonRoot)
    $forgePath = Join-Path $AddonRoot "forge.json"
    if (-not (Test-Path $forgePath)) { return $null }
    $backupRoot = Join-Path $AddonRoot "Backups"
    if (-not (Test-Path $backupRoot)) {
        New-Item -ItemType Directory -Path $backupRoot -Force | Out-Null
    }
    $dateStr = Get-Date -Format "yyyy-MM-dd_HH-mm-ss"
    $bakName = "forge.json_$dateStr.bak"
    $bakPath = Join-Path $backupRoot $bakName
    try {
        Move-Item -LiteralPath $forgePath -Destination $bakPath -Force -ErrorAction Stop
        Write-Host "  -> $bakName" -ForegroundColor DarkGray
        return $bakPath
    } catch {
        Write-Host "  -> Ошибка переноса forge.json: $($_.Exception.Message)" -ForegroundColor Red
        return $null
    }
}
