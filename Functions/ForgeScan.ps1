# =============================================
# Functions/ForgeScan.ps1
# =============================================

# Обход дерева с учетом .gitignore и служебных каталогов
function Get-ForgeScanFiles {
    param(
        [Parameter(Mandatory)][string]$RootPath,
        [string[]]$ExcludeDirs  = @('Packages', 'Backups', '.git'),
        [string[]]$ExcludeFiles = @('.gitignore')
    )

    $filter = [GitignoreFilter]::new($RootPath)
    $result = [System.Collections.Generic.List[PSCustomObject]]::new()
    $stack  = [System.Collections.Generic.Stack[string]]::new()
    $stack.Push("")

    while ($stack.Count -gt 0) {
        $rel  = $stack.Pop()
        $full = if ($rel) { Join-Path $RootPath $rel } else { $RootPath }

        $dirs = Get-ChildItem -LiteralPath $full -Directory -Force -ErrorAction SilentlyContinue
        foreach ($dir in $dirs) {
            if ($ExcludeDirs -contains $dir.Name) { continue }
            $childRel = if ($rel) { "$rel/$($dir.Name)" } else { $dir.Name }
            if ($filter.IsIgnored($childRel, $true)) { continue }
            $stack.Push($childRel)
        }

        $files = Get-ChildItem -LiteralPath $full -File -Force -ErrorAction SilentlyContinue
        foreach ($file in $files) {
            if ($ExcludeFiles -contains $file.Name) { continue }
            $fileRel = if ($rel) { "$rel/$($file.Name)" } else { $file.Name }
            $result.Add([PSCustomObject]@{
                Dir     = $rel
                Name    = $file.Name
                Allowed = (-not $filter.IsIgnored($fileRel, $false))
            })
        }
    }

    return $result
}

# Сжатие однотипных файлов в маску, маска допустима только при полном совпадении набора
function Get-ForgeDownloadList {
    param(
        [Parameter(Mandatory)][string]$RootPath,
        [string[]]$ExcludeDirs  = @('Packages', 'Backups', '.git'),
        [string[]]$ExcludeFiles = @('.gitignore'),
        [int]$MinFilesForWildcard = 3
    )

    $files = Get-ForgeScanFiles -RootPath $RootPath -ExcludeDirs $ExcludeDirs -ExcludeFiles $ExcludeFiles
    $list  = [System.Collections.Generic.List[string]]::new()

    foreach ($dirGroup in ($files | Group-Object -Property Dir)) {
        $dir = $dirGroup.Name
        $prefix = if ($dir) { "$dir/" } else { "" }
        $byExt = $dirGroup.Group | Group-Object -Property { [System.IO.Path]::GetExtension($_.Name).ToLower() }

        foreach ($extGroup in $byExt) {
            $allowed = @($extGroup.Group | Where-Object { $_.Allowed })
            if ($allowed.Count -eq 0) { continue }
            $total = $extGroup.Group.Count
            $ext   = [System.IO.Path]::GetExtension($allowed[0].Name)

            if ($ext -and $allowed.Count -eq $total -and $allowed.Count -ge $MinFilesForWildcard) {
                $list.Add("$prefix*$ext")
            } else {
                foreach ($file in $allowed) { $list.Add("$prefix$($file.Name)") }
            }
        }
    }

    $sorted = $list | Sort-Object -Property `
        @{ Expression = { if ($_ -match '/') { 0 } else { 1 } } }, `
        @{ Expression = { $_ } }

    return [string[]]@($sorted)
}
