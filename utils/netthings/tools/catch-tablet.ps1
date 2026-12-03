# catch-tablet.ps1: run in an Administrator PowerShell.
#   powershell -ExecutionPolicy Bypass -File catch-tablet.ps1  (copy it to Windows first)
# Polls usbipd every 200 ms. When a NetThings tablet appears (Android
# 1f3a:1002, FEL 1f3a:efe8, U-Boot console 1f3a:1010 or Linux gadget
# 0525:a4a7), it force-binds it once and attaches it to
# WSL. Stop it with Ctrl+C.
$bound = @{}
$lastAttach = @{}
Write-Host "catch-tablet: waiting for 1f3a:1002 / efe8 / 1010, 0525:a4a7 (Ctrl+C to stop)"
while ($true) {
    $lines = usbipd list 2>$null | Select-String -Pattern '(1f3a:(1002|efe8|1010)|0525:a4a7)'
    foreach ($m in $lines) {
        $line = $m.Line
        $bus = ($line -split '\s+')[0]
        $key = ($line -replace '\s{2,}(Not shared|Shared.*|Allowed|Attached)\s*$', '')
        if ($line -match 'Attached\s*$') { continue }
        if (-not $bound.ContainsKey($key)) {
            Write-Host "$(Get-Date -f HH:mm:ss.fff) seen: $line"
            usbipd bind --force --busid $bus 2>&1 | Select-String -Pattern 'error|warning|Exception' | Select-Object -First 1 | Out-Host
            # Retry on the next poll if the device went away under the bind.
            if ($LASTEXITCODE -eq 0) { $bound[$key] = $true; Write-Host "  force-bound" }
        }
        $now = Get-Date
        if (-not $lastAttach.ContainsKey($bus) -or ($now - $lastAttach[$bus]).TotalMilliseconds -gt 1500) {
            $lastAttach[$bus] = $now
            Write-Host "$(Get-Date -f HH:mm:ss.fff) attach $bus"
            usbipd attach --wsl --busid $bus 2>&1 | Select-String -Pattern 'error|attached' | Out-Host
        }
    }
    Start-Sleep -Milliseconds 200
}
