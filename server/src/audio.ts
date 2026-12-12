import { randomBytes } from 'node:crypto';
import { mkdir, readFile, unlink, writeFile } from 'node:fs/promises';
import { join } from 'node:path';

export interface SavedAudio {
  fileName: string;
  url: string;
  expiresAt: number;
}

export class AudioStore {
  private readonly expirations = new Map<string, number>();

  constructor(
    private readonly directory: string,
    private readonly ttlMs = 15 * 60 * 1000,
  ) {}

  async save(audio: Buffer): Promise<SavedAudio> {
    await mkdir(this.directory, { recursive: true });
    await this.removeExpired();
    const fileName = `${randomBytes(24).toString('hex')}.mp3`;
    const expiresAt = Date.now() + this.ttlMs;
    this.expirations.set(fileName, expiresAt);
    await writeFile(join(this.directory, fileName), audio, { flag: 'wx' });
    return {
      fileName,
      url: `/audio/${fileName}`,
      expiresAt,
    };
  }

  async read(fileName: string): Promise<Buffer | null> {
    if (!/^[a-f0-9]{48}\.mp3$/.test(fileName)) return null;
    const expiresAt = this.expirations.get(fileName);
    if (!expiresAt || expiresAt <= Date.now()) {
      this.expirations.delete(fileName);
      return null;
    }
    try {
      return await readFile(join(this.directory, fileName));
    } catch {
      this.expirations.delete(fileName);
      return null;
    }
  }

  private async removeExpired(): Promise<void> {
    const now = Date.now();
    const removals: Promise<unknown>[] = [];
    for (const [fileName, expiresAt] of this.expirations) {
      if (expiresAt <= now) {
        this.expirations.delete(fileName);
        removals.push(unlink(join(this.directory, fileName)).catch(() => undefined));
      }
    }
    await Promise.all(removals);
  }
}
