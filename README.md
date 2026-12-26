# Safe Code 備份及解除安裝

Windows 同 MacBook 各做一次。請用當初安裝 Safe Code 嘅電腦帳戶。唔使下載 ZIP 或登入 GitHub。

先儲存好工作，退出 Safe Code 同 CloudCLI。Mac 請按 Command + Q。Windows 請保留 VMware Workstation，工具會用佢確認虛擬機已關機。

備份會放喺桌面，可能有密碼同私人檔案，請預留足夠空間。如果桌面有雲端同步，先暫停同步。完成後將備份搬去安全、唔會同步嘅位置先再開返。

## Windows

按 Win + R，輸入 `powershell`，按 Enter。複製下面成行指令，貼上再按 Enter。

```powershell
& {$f="$env:TEMP\$([guid]::NewGuid()).ps1";try {Invoke-WebRequest -UseBasicParsing 'https://raw.githubusercontent.com/jowilksasella/safecode-uninstall/V0/Windows.ps1' -OutFile $f -ErrorAction Stop;if ([BitConverter]::ToString([Security.Cryptography.SHA256]::Create().ComputeHash([IO.File]::ReadAllBytes($f))).Replace('-','') -eq '7f0742cdcc5e0a7b78f2acd498a446f7072128ceababaef504689fc40c38e881') {powershell.exe -NoProfile -ExecutionPolicy RemoteSigned -File $f} else {throw 'Hash mismatch'}} finally {[IO.File]::Delete($f)} }
```

## MacBook

按 Command + 空白鍵，輸入 `Terminal`，按 Enter。複製下面成行指令，貼上再按 Enter。如果 Terminal 要求存取桌面，請按「允許」。

```sh
(f=$(mktemp) || exit 1; trap 'rm -f "$f"' EXIT; curl -qfsS 'https://raw.githubusercontent.com/jowilksasella/safecode-uninstall/V0/Mac.sh' -o "$f" && printf '%s  %s\n' 'd386704c79d58fd2ca9580e013811b49944107a6ba13149d939e47b2c7af4c91' "$f" | shasum -a 256 -c - && /bin/bash "$f")
```

## 確認同備份

1. 指令會下載指定版本嘅 [Windows 腳本](Windows.ps1) 或 [Mac 腳本](Mac.sh)，核對 SHA-256，確認一致先執行。見到提示後，請核對安裝位置。輸入大楷 `YES` 再按 Enter 繼續，直接按 Enter 就取消。
2. 工具會確認本機虛擬機已停止，備份到桌面並逐個檔案核對，再移除 Safe Code、專用虛擬機、相關設定同捷徑。期間請勿重開程式或關閉視窗。
3. 見到「備份及解除安裝完成」同桌面 `SafeCode-Backup-…` 資料夾入面有 `DONE.txt` 就完成。如果出現錯誤或 `.incomplete`，請保留原檔同備份，唔好直接重裝。
4. `Shared` 係共享檔案。只存喺 Ubuntu 嘅 project 會留喺 `Recovery` 入面嘅虛擬硬碟，請保留成個備份資料夾，唔好傳俾其他人。

只適用於使用 Safe Code 專用啟動器嘅 VMware Workstation 或 Lima 安裝。工具唔會上傳備份、移除其他虛擬機、卸載 VMware Workstation 或 Windows App，亦唔會更改遠端 VPS 或續費。
