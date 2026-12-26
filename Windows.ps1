# Windows PowerShell 5.1+. Run as the user who installed Safe Code.
[CmdletBinding()]
param([string]$InstallDir, [switch]$Preview)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Assert-LocalPath([string]$Path) {
    if ($Path -notmatch '^[a-z]:\\' -or $Path.Substring(2).Contains(':') -or
        $Path -ne [IO.Path]::GetFullPath($Path) -or $Path.Length -le 3) {
        throw "路徑不安全或唔係本機資料夾：$Path"
    }
    for ($p = $Path; $p; $p = [IO.Path]::GetDirectoryName($p)) {
        if ([IO.File]::GetAttributes($p) -band [IO.FileAttributes]::ReparsePoint) {
            throw "發現連結、雲端佔位檔或掛載點，請先檢查：$p"
        }
    }
}
function Get-ShortcutTarget([string]$Path) {
    Assert-LocalPath $Path
    (New-Object -ComObject WScript.Shell).CreateShortcut($Path)
}
function Find-SafeCodeRoot([string]$Desktop, [string]$Requested) {
    if ($Requested) { return [IO.Path]::GetFullPath($Requested).TrimEnd('\') }
    $possible = @('C:\VMs')
    foreach ($name in 'Safe Code.lnk','1_一鍵啟動_SafeCode(自動連動背景虛擬機).lnk') {
        $link = Join-Path $Desktop $name
        if ([IO.File]::Exists($link)) {
            $target = (Get-ShortcutTarget $link).TargetPath
            if ($target -like '*\SafeCode-Launcher.exe') { $possible += [IO.Path]::GetDirectoryName($target) }
        }
    }
    $info = Join-Path $Desktop 'SafeCode_連線資訊.txt'
    if ([IO.File]::Exists($info)) {
        Assert-LocalPath $info
        $match = [regex]::Match([IO.File]::ReadAllText($info), '(?m)^安裝目錄\s*:\s*([A-Za-z]:\\[^\r\n]+)')
        if ($match.Success) { $possible += $match.Groups[1].Value.Trim().TrimEnd('\') }
    }
    $found = @($possible | Where-Object {
        $_ -match '^[a-z]:\\' -and [IO.File]::Exists("$_\SafeCode-Launcher.json")
    } | Sort-Object -Unique)
    if ($found.Count -ne 1) { throw '搵唔到唯一嘅安裝目錄。可能已經解除安裝，或需要用 -InstallDir 指定原本嘅安裝位置。' }
    $found[0]
}
function Assert-SafeCodeClosed {
    if (Get-Process -Name 'SafeCode','SafeCode-Launcher' -ErrorAction SilentlyContinue) {
        throw '請先儲存工作、完全退出 Safe Code 同啟動器，再試一次。'
    }
}
function Stop-LocalVM([string]$Vmx, [switch]$CheckOnly) {
    $tool = [IO.Path]::Combine([Environment]::GetFolderPath('ProgramFilesX86'),'VMware\VMware Workstation\vmrun.exe')
    if (![IO.File]::Exists($tool)) { throw '搵唔到 VMware vmrun，未能確認虛擬機已關機。' }
    for ($attempt = 0; $attempt -lt 2; $attempt++) {
        $list = @(& $tool -T ws list)
        if ($LASTEXITCODE -ne 0 -or !$list.Count -or $list[0] -notmatch ':\s*(\d+)\s*$') {
            throw 'VMware 未能確認虛擬機狀態。'
        }
        $count = [int]$Matches[1]
        $running = @($list | Where-Object { $_ -match '\.vmx\s*$' } | ForEach-Object { $_.Trim() })
        if ($count -ne $running.Count) { throw '未能讀取 VMware 執行清單。' }
        if ($running -notcontains $Vmx) { break }
        if ($CheckOnly -or $attempt) { throw '虛擬機仲運行緊，請先喺 Ubuntu 正常關機。' }
        Write-Host '正在正常關閉 SafeCode-Ubuntu…'
        & $tool -T ws stop $Vmx soft | Out-Host
        if ($LASTEXITCODE -ne 0) { throw '未能正常關閉虛擬機。請先喺 Ubuntu 關機，唔好強制斷電。' }
        Start-Sleep -Seconds 2
    }
    if ([IO.Directory]::GetFileSystemEntries([IO.Path]::GetDirectoryName($Vmx),'*.lck').Length) {
        throw 'VMware 仍然鎖住虛擬機，請關閉相關視窗後再試。'
    }
}
function Get-FileDigest([string]$Path) {
    $stream = [IO.File]::OpenRead($Path)
    $sha = [Security.Cryptography.SHA256]::Create()
    try { [BitConverter]::ToString($sha.ComputeHash($stream)).Replace('-','') }
    finally { $stream.Dispose(); $sha.Dispose() }
}
function Add-TreeEntry($Entries, [string]$Source, [string]$Relative, [string]$ParentRoot) {
    if (!$Source.StartsWith($ParentRoot + '\',[StringComparison]::OrdinalIgnoreCase)) { throw "超出安裝位置：$Source" }
    $attrs = [IO.File]::GetAttributes($Source)
    if ($attrs -band [IO.FileAttributes]::ReparsePoint) { throw "唔會跟隨連結或雲端佔位檔：$Source" }
    $isDir = [bool]($attrs -band [IO.FileAttributes]::Directory)
    $size = if ($isDir) { 0 } else { [IO.FileInfo]::new($Source).Length }
    $Entries.Add([pscustomobject]@{Path=$Source; Rel=$Relative; Dir=$isDir; Size=$size; Hash=''; Stamp=[IO.File]::GetLastWriteTimeUtc($Source).Ticks})
    if ($isDir) {
        foreach ($file in [IO.Directory]::EnumerateFileSystemEntries($Source)) {
            Add-TreeEntry $Entries $file ($Relative + '\' + [IO.Path]::GetFileName($file)) $ParentRoot
        }
    }
}
function Get-Inventory($Plan) {
    $entries = New-Object 'System.Collections.Generic.List[object]'
    foreach ($p in $Plan) {
        Assert-LocalPath $p.Source
        Add-TreeEntry $entries $p.Source $p.Rel ([IO.Path]::GetDirectoryName($p.Source))
    }
    return ,$entries
}
function Add-OwnedPath($Plan, [string]$Source, [string]$Rel) {
    if (!(Test-Path -LiteralPath $Source)) { return }
    Assert-LocalPath $Source
    foreach ($other in $Plan) {
        if (("$Source\").StartsWith($other.Source+'\',[StringComparison]::OrdinalIgnoreCase) -or
            ($other.Source+'\').StartsWith("$Source\",[StringComparison]::OrdinalIgnoreCase)) { throw '安裝位置重疊。' }
    }
    $Plan.Add([pscustomobject]@{ Source=$Source; Rel=$Rel })
}
function New-RemovalPlan([string]$Root, [string]$Desktop, [string]$Local) {
    Assert-LocalPath $Root
    Assert-LocalPath $Desktop
    Assert-LocalPath $Local
    if ($Root -in @($Desktop,$Local,$HOME,$env:windir,$env:ProgramFiles,"$Local\Programs")) { throw '唔可以用系統或個人目錄作為安裝位置。' }
    $cfgPath = "$Root\SafeCode-Launcher.json"
    $vmx = "$Root\SafeCode-Ubuntu\SafeCode-Ubuntu.vmx"
    $app = "$Local\Programs\Safe Code"
    foreach ($f in $cfgPath,$vmx,"$Root\SafeCode-Ubuntu\system.vmdk") {
        Assert-LocalPath $f
        if (![IO.File]::Exists($f) -or [IO.FileInfo]::new($f).Length -eq 0) { throw "缺少必要檔案：$f" }
    }
    $cfg = [IO.File]::ReadAllText($cfgPath) | ConvertFrom-Json
    if ($cfg.vmxPath -ne $vmx -or $cfg.safeCodeExe -ne "$app\SafeCode.exe" -or
        [IO.File]::ReadAllText($vmx) -notmatch '(?im)^\s*displayName\s*=\s*"SafeCode-Ubuntu\b') {
        throw '安裝記錄同實際路徑唔一致，請用安裝時嘅 Windows 帳戶執行。'
    }
    if ([IO.Directory]::Exists($app) -and ![IO.File]::Exists("$app\SafeCode.exe")) { throw '未能確認 Safe Code 程式目錄。' }
    $plan = New-Object 'System.Collections.Generic.List[object]'
    Add-OwnedPath $plan "$Root\Shared" 'Shared'
    foreach ($name in 'SafeCode-Ubuntu','SafeCode-Launcher.exe','Stop_SafeCode_Server.bat','Open_CloudCLI_Direct.ps1',
        'Open_CloudCLI_Direct.bat','Update_CloudCLI_Latest.bat','Uninstall-SafeCode.ps1') {
        Add-OwnedPath $plan "$Root\$name" "Recovery\Install\$name"
    }
    if ([IO.Directory]::Exists("$Root\VPS_Node_Backup")) {
        Add-OwnedPath $plan "$Root\VPS_Node_Backup\vless_link.txt" 'Recovery\Install\VPS_Node_Backup\vless_link.txt'
    }
    Add-OwnedPath $plan $app 'Recovery\Program'
    Add-OwnedPath $plan "$Local\SafeCode" 'Recovery\LocalData'
    $links = @{
        'Safe Code.lnk'='SafeCode-Launcher.exe'
        '1_一鍵啟動_SafeCode(自動連動背景虛擬機).lnk'='SafeCode-Launcher.exe'
        '2_立即暫停背景虛擬機(釋放記憶體).lnk'='SafeCode-Launcher.exe'
        '3_一鍵升級_CloudCLI網頁版到最新.lnk'='Update_CloudCLI_Latest.bat'
        'VM共享資料夾 (與虛擬機互傳檔案).lnk'='Shared'
        '5_免SafeCode高速打開CloudCLI網頁.lnk'='Open_CloudCLI_Direct.bat'
        'Uninstall Safe Code.lnk'='Uninstall-SafeCode.ps1'
    }
    foreach ($name in $links.Keys) {
        $path = "$Desktop\$name"
        if (![IO.File]::Exists($path)) { continue }
        $shortcut = Get-ShortcutTarget $path
        $target = "$Root\$($links[$name])"
        if ($shortcut.TargetPath -eq $target -or ($name -eq 'Safe Code.lnk' -and $shortcut.TargetPath -eq "$app\SafeCode.exe") -or ($name -eq 'Uninstall Safe Code.lnk' -and
            $shortcut.TargetPath -like '*\powershell.exe' -and $shortcut.Arguments.Contains('"' + $target + '"'))) {
            Add-OwnedPath $plan $path "Recovery\Desktop\$name"
        }
    }
    $info = "$Desktop\SafeCode_連線資訊.txt"
    if ([IO.File]::Exists($info)) {
        Assert-LocalPath $info
        $details = [IO.File]::ReadAllText($info)
        if ($details.StartsWith('=== Safe Code (Windows') -and $details.Contains($Root)) {
            Add-OwnedPath $plan $info 'Recovery\Desktop\SafeCode_連線資訊.txt'
        }
    }
    Add-OwnedPath $plan $cfgPath 'Recovery\Install\SafeCode-Launcher.json'
    foreach ($p in $plan) {
        if (("$Desktop\").StartsWith($p.Source+'\',[StringComparison]::OrdinalIgnoreCase)) { throw '桌面設於備份來源內。' }
    }
    return ,$plan
}
function Confirm-Unchanged($Entries, $Plan, [string]$Dest) {
    $updated = Get-Inventory $Plan
    if ($updated.Count -ne $Entries.Count) { throw '備份期間檔案數量有變。' }
    $byPath = @{}
    foreach ($e in $updated) { $byPath[$e.Path] = $e }
    foreach ($e in $Entries) {
        $now = $byPath[$e.Path]
        $copy = "$Dest\$($e.Rel)"
        Assert-LocalPath $copy
        if (!$now -or $now.Dir -ne $e.Dir -or $now.Stamp -ne $e.Stamp -or $now.Size -ne $e.Size) {
            throw "備份時有改動：$($e.Path)"
        }
        if (!$e.Dir) {
            $e.Hash = Get-FileDigest $copy
            if ($e.Hash -ne (Get-FileDigest $e.Path)) { throw "SHA-256 核對失敗：$($e.Path)" }
        }
    }
}
function Invoke-SafeCodeBackup([string]$Root, [string]$Desktop, [string]$Local, [switch]$PreviewOnly) {
    $plan = New-RemovalPlan $Root $Desktop $Local
    Write-Host "安裝位置：$Root"
    Write-Host "備份位置：$Desktop\SafeCode-Backup-Windows-日期時間"
    Write-Host '會備份並移除本機 Safe Code、專用虛擬機、Shared、設定同相關桌面捷徑。保留 VMware、其他虛擬機同遠端 VPS。'
    Write-Host '備份包括虛擬硬碟、密碼同私人資料，桌面如果有雲端同步，請先暫停同步。唔好將備份傳俾其他人。' -ForegroundColor Yellow
    if ($PreviewOnly) { $plan.Source; return }
    Assert-SafeCodeClosed
    if ((Read-Host '儲存好工作後輸入 YES 繼續，直接按 Enter 取消') -cne 'YES') {
        Write-Host '已取消，無移除任何檔案。'; return
    }
    $vmx = "$Root\SafeCode-Ubuntu\SafeCode-Ubuntu.vmx"
    Stop-LocalVM $vmx
    $inventory = Get-Inventory $plan
    [long]$bytes = 0
    foreach ($e in $inventory) { $bytes += $e.Size }
    $drive = [IO.DriveInfo]::new([IO.Path]::GetPathRoot($Desktop))
    Write-Host ('備份大小約 {0:N2} GB，請勿重開程式或關閉視窗。' -f ($bytes/1GB))
    if ($drive.AvailableFreeSpace -lt ($bytes + 64MB)) { throw '桌面所在磁碟空間不足，未有移除檔案。' }
    $id = (Get-Date -Format 'yyyyMMdd-HHmmss') + '-' + [guid]::NewGuid().ToString('N').Substring(0,8)
    $final = "$Desktop\SafeCode-Backup-Windows-$id"
    $temp = "$final.incomplete"
    if ((Test-Path -LiteralPath $temp) -or (Test-Path -LiteralPath $final)) { throw '備份路徑重複。' }
    [void][IO.Directory]::CreateDirectory($temp)
    Assert-LocalPath $temp
    Write-Host "[1/3] 正在複製到 $temp"
    foreach ($e in $inventory) {
        $to = "$temp\$($e.Rel)"
        if ($e.Dir) { [void][IO.Directory]::CreateDirectory($to); continue }
        [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($to))
        if ($e.Size -ge 256MB) { Write-Host "  $($e.Rel)" }
        [IO.File]::Copy($e.Path,$to,$false)
    }
    Write-Host '[2/3] 正在逐個檔案核對 SHA-256，大型虛擬硬碟需時較長。'
    Confirm-Unchanged $inventory $plan $temp
    $inventory | Select-Object Rel,Size,Hash,Dir | Export-Csv -LiteralPath "$temp\SHA256.csv" -Encoding UTF8 -NoTypeInformation
    $plan | Export-Csv -LiteralPath "$temp\Locations.csv" -Encoding UTF8 -NoTypeInformation
    [IO.File]::WriteAllLines("$temp\請先閱讀.txt", [string[]]@(
        'Shared 係主機共享資料夾，檔案可以直接打開。如原本無呢個資料夾，備份亦唔會有。'
        '只存喺 Ubuntu 嘅 project 喺 Recovery\Install\SafeCode-Ubuntu 虛擬硬碟內。'
        '要取回檔案，先複製整個虛擬機資料夾去另一個位置，用 VMware 開副本入面嘅 .vmx。'
        '還原前檢查共享及網絡設定。原本檔案位置見 Locations.csv，檔案雜湊見 SHA256.csv。'
        'Recovery 可能含登入及連線資料，請妥善保存。請勿直接執行備份內嘅程式或捷徑。'
    ), [Text.Encoding]::UTF8)
    Assert-SafeCodeClosed
    Stop-LocalVM $vmx -CheckOnly
    [IO.Directory]::Move($temp,$final)
    Write-Host "[3/3] 備份已核對：$final"
    # Remove only individual inventoried files. Never recurse over an installation root.
    # Recheck metadata and parents immediately before unlinking. A late new file blocks rmdir.
    try {
        foreach ($group in $plan) {
            $members = @($inventory | Where-Object { $_.Path -eq $group.Source -or $_.Path.StartsWith($group.Source+'\',[StringComparison]::OrdinalIgnoreCase) })
            for ($i=$members.Count-1; $i -ge 0; $i--) {
                $e = $members[$i]
                Assert-LocalPath $e.Path
                Assert-LocalPath "$final\$($e.Rel)"
                if ($e.Dir) { [IO.Directory]::Delete($e.Path,$false); continue }
                $f = [IO.FileInfo]::new($e.Path)
                if ($f.LastWriteTimeUtc.Ticks -ne $e.Stamp -or $f.Length -ne $e.Size) { throw '原檔有改動。' }
                if ($f.IsReadOnly) { $f.IsReadOnly = $false }
                [IO.File]::Delete($e.Path)
            }
        }
    } catch { throw "備份已完成，移除未完成。請保留 $final 。$($_.Exception.Message)" }
    foreach ($d in "$Root\VPS_Node_Backup",$Root) {
        if ([IO.Directory]::Exists($d)) {
            Assert-LocalPath $d
            if (![IO.Directory]::GetFileSystemEntries($d).Length) {
                try { [IO.Directory]::Delete($d,$false) } catch { Write-Warning "已保留空目錄 $d" }
            }
        }
    }
    [IO.File]::WriteAllText("$final\DONE.txt",'Safe Code backup and removal finished.')
    Write-Host "備份及解除安裝完成：$final" -ForegroundColor Green
}

try {
    $desktop = [Environment]::GetFolderPath('DesktopDirectory')
    $local = [Environment]::GetFolderPath('LocalApplicationData')
    $root = Find-SafeCodeRoot $desktop $InstallDir
    Invoke-SafeCodeBackup $root $desktop $local -PreviewOnly:$Preview
} catch {
    Write-Host "已停止，請保留原本檔案同所有備份。$($_.Exception.Message)" -ForegroundColor Red
    exit 1
}
