# Apply tool-tag LBH/TL migration on CT 105 and verify fields exist.
# Run from laptop (repo root):  powershell -File .\deploy\ct105_tool_tag_lbh_tl.ps1
$ErrorActionPreference = 'Stop'
$ct = 'root@192.168.20.101'
$repo = Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
if (-not (Test-Path (Join-Path $repo '.git'))) { $repo = Get-Location }

$f = '1777250000_inventory_tool_tag_lbh_tl.js'
$src = Join-Path $repo "pb_migrations\$f"
if (-not (Test-Path -LiteralPath $src)) { Write-Error "Missing $src"; exit 1 }

Write-Host "scp $f ..." -ForegroundColor Cyan
scp $src "${ct}:/opt/pocketbase-erp-dev/pb_migrations/"

# One-line remote only. Strip Windows CRLF — PB JSVM fails on CRLF migrations.
Write-Host "Strip CRLF + restart PocketBase..." -ForegroundColor Cyan
ssh $ct "sed -i 's/\r`$//' /opt/pocketbase-erp-dev/pb_migrations/1777250000_inventory_tool_tag_lbh_tl.js && systemctl restart pocketbase-erp-dev && sleep 3 && systemctl is-active pocketbase-erp-dev && curl -sS http://127.0.0.1:8091/api/health"

Write-Host "Migration file on CT..." -ForegroundColor Cyan
ssh $ct 'ls -la /opt/pocketbase-erp-dev/pb_migrations/1777250000_inventory_tool_tag_lbh_tl.js'

Write-Host "Recent PocketBase log..." -ForegroundColor Cyan
ssh $ct 'journalctl -u pocketbase-erp-dev -n 30 --no-pager'

Write-Host "migration row 177725..." -ForegroundColor Cyan
ssh $ct 'echo SELECT file FROM _migrations | sqlite3 /opt/pocketbase-erp-dev/pb_data/data.db | grep 177725'

Write-Host "inventory fields (expect lbh + tl)..." -ForegroundColor Cyan
ssh $ct 'echo SELECT name, fields FROM _collections | sqlite3 /opt/pocketbase-erp-dev/pb_data/data.db | grep -E "^inventory|^tools" | tr "," "\n" | grep -E "\"name\":\"(lbh|tl)\"" | head -10'

Write-Host ""
Write-Host "Expect 177725 in _migrations and lbh/tl on inventory." -ForegroundColor Green
Write-Host "Then: git pull && .\scripts\buildapk_shop.bat  (About commit e4d4431+)." -ForegroundColor Yellow
