# 知栖智播 · 跨网络穿透启动器
# 作用：用 cpolar 把本机 8787 授权服务映射到公网 HTTPS 地址，
#      手机在任意网络都能激活和校验，不要求与电脑同一 Wi-Fi。
$ErrorActionPreference = 'Stop'
$OutputEncoding = [System.Text.Encoding]::UTF8
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8

$cpolar = 'C:\Users\DELL\.local\cpolar\cpolar\cpolar.exe'
if (-not (Test-Path $cpolar)) {
  $found = Get-Command cpolar -ErrorAction SilentlyContinue
  if ($found) { $cpolar = $found.Source }
}
if (-not (Test-Path $cpolar)) {
  Write-Host "没有找到 cpolar 客户端。" -ForegroundColor Red
  Write-Host "请先从 https://www.cpolar.com/download 下载安装后重试。"
  Read-Host "按回车退出"
  exit 1
}

# 1. 授权服务是否在运行
try {
  $health = Invoke-RestMethod -Uri 'http://127.0.0.1:8787/health' -TimeoutSec 3
  if ($health.status -ne 'ok') { throw 'bad health' }
  Write-Host "授权服务正常：$($health.service)" -ForegroundColor Green
} catch {
  Write-Host "本机 8787 授权服务没有运行，请先启动授权服务再运行本脚本。" -ForegroundColor Red
  Read-Host "按回车退出"
  exit 1
}

# 2. 是否已配置 authtoken
$configPath = Join-Path $env:USERPROFILE '.cpolar\cpolar.yml'
$hasToken = $false
if (Test-Path $configPath) {
  $content = Get-Content $configPath -Raw -ErrorAction SilentlyContinue
  if ($content -match 'authtoken:\s*\S+') { $hasToken = $true }
}
if (-not $hasToken) {
  Write-Host ""
  Write-Host "首次使用需要你的 cpolar 账号令牌（authtoken）。" -ForegroundColor Yellow
  Write-Host "获取方式：登录 https://dashboard.cpolar.com/auth 复制 authtoken。" -ForegroundColor Yellow
  Write-Host "注意：authtoken 只保存在这台电脑上，不要发给别人。" -ForegroundColor Yellow
  $token = Read-Host "请粘贴 authtoken 后回车"
  if ([string]::IsNullOrWhiteSpace($token)) {
    Write-Host "没有输入 authtoken，已取消。" -ForegroundColor Red
    Read-Host "按回车退出"
    exit 1
  }
  & $cpolar authtoken $token.Trim()
  Write-Host "authtoken 已保存。" -ForegroundColor Green
}

# 3. 启动隧道
Write-Host "正在启动 8787 端口穿透…"
Start-Process -FilePath $cpolar -ArgumentList 'http', '8787' -WindowStyle Hidden | Out-Null

# 4. 读取公网地址
$publicUrl = $null
for ($i = 0; $i -lt 20; $i++) {
  Start-Sleep -Milliseconds 800
  foreach ($port in 4040, 9200) {
    try {
      $tunnels = Invoke-RestMethod -Uri "http://127.0.0.1:$port/api/tunnels" -TimeoutSec 2
      $url = ($tunnels.tunnels | Where-Object { $_.public_url -like 'https://*' } | Select-Object -First 1).public_url
      if (-not $url) {
        $url = ($tunnels.tunnels | Select-Object -First 1).public_url
      }
      if ($url) { $publicUrl = $url; break }
    } catch { }
  }
  if ($publicUrl) { break }
}

Write-Host ""
if ($publicUrl) {
  Write-Host "穿透地址已就绪：" -ForegroundColor Green
  Write-Host "  $publicUrl" -ForegroundColor Cyan
  Set-Clipboard -Value $publicUrl
  Write-Host "（已复制到剪贴板）"
  Write-Host ""
  Write-Host "接下来：打开授权后台 → 系统状态 → 激活与跨网络设置 → 把上面的地址填进「手机访问的服务器地址」→ 保存。" -ForegroundColor Yellow
  Write-Host "保存后重新生成二维码，手机用扫码或短码即可激活。" -ForegroundColor Yellow
  Write-Host ""
  Write-Host "注意：关闭这台电脑或结束 cpolar 进程后地址会失效；免费版每次启动地址可能变化。" -ForegroundColor DarkGray
} else {
  Write-Host "隧道已启动，但暂时读不到公网地址。" -ForegroundColor Yellow
  Write-Host "请打开 http://localhost:9200 查看 cpolar 面板里的公网地址，填到后台「手机访问的服务器地址」。" -ForegroundColor Yellow
}
Read-Host "按回车关闭此窗口（穿透会继续在后台运行）"
