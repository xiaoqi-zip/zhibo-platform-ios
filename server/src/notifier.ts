import { spawn } from 'node:child_process';
import { fileURLToPath } from 'node:url';

const TOAST_SCRIPT = fileURLToPath(new URL('../scripts/toast.ps1', import.meta.url));

export interface NewDeviceNotice {
  deviceModel: string;
  osVersion: string;
  appVersion: string;
  maskedKey: string;
}

/**
 * 新手机首次激活时在电脑上弹 Windows 系统通知。
 * 只在 Windows 上执行；失败不影响激活流程，也不阻塞请求。
 */
export function notifyNewDevice(notice: NewDeviceNotice): void {
  if (process.platform !== 'win32') return;
  if (process.env.NOTIFY_NEW_DEVICE === 'false') return;
  // 自动化测试里不弹系统通知
  if (process.env.VITEST) return;
  const title = '栖息智播 · 新手机已激活';
  const body = `${notice.deviceModel} / ${notice.osVersion} / App ${notice.appVersion}（密钥 ${notice.maskedKey}）`;
  try {
    const child = spawn('powershell.exe', [
      '-NoProfile',
      '-NonInteractive',
      '-ExecutionPolicy',
      'Bypass',
      '-File',
      TOAST_SCRIPT,
      '-Title',
      title,
      '-Body',
      body,
    ], { windowsHide: true, detached: true, stdio: 'ignore' });
    child.on('error', () => { /* 通知失败不影响激活 */ });
    child.unref();
  } catch {
    // 通知只是提醒手段，任何异常都不应中断激活
  }
}
