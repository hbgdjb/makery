/** Workspace file browsing, chunked download, and staged uploads. */
import { ReadableStream } from 'node:stream/web';
import type { GatewayConfig } from './config.js';
import { resolveAgent, resolveFileScope, service, workspacePath } from './dsh-services.js';
import { RpcError } from './protocol.js';
import type { HostContext } from './types.js';
import { randomId } from './util.js';

type AnyRecord = Record<string, any>;

interface UploadState {
  sessionId: string;
  name: string;
  chunks: Buffer[];
  size: number;
  declaredSize: number;
  mediaType?: string;
  lastTouchMs: number;
}

interface DownloadState {
  sessionId: string;
  path: string;
  size: number;
  name: string;
  lastTouchMs: number;
}

function base64Of(data: unknown): string {
  if (typeof data === 'string') return data;
  if (data instanceof Uint8Array) return Buffer.from(data).toString('base64');
  if (data instanceof ArrayBuffer) return Buffer.from(new Uint8Array(data)).toString('base64');
  return '';
}

export class FileBridge {
  private readonly uploads = new Map<string, UploadState>();
  private readonly downloads = new Map<string, DownloadState>();
  /** An interrupted upload/download must not pin memory for the Host lifetime. */
  private static readonly staleMs = 5 * 60_000;

  constructor(
    private readonly ctx: HostContext,
    private readonly config: GatewayConfig,
    private readonly log: (level: 'info' | 'warn', message: string, error?: unknown) => void,
  ) {}

  private workspaceFiles(): AnyRecord {
    return service<AnyRecord>(this.ctx, 'workspaceFiles');
  }

  /** Drop staged transfers whose phone disappeared or closed the page. */
  private sweepStale(): void {
    const now = Date.now();
    for (const [id, state] of this.uploads) {
      if (now - state.lastTouchMs > FileBridge.staleMs) this.uploads.delete(id);
    }
    for (const [id, state] of this.downloads) {
      if (now - state.lastTouchMs > FileBridge.staleMs) this.downloads.delete(id);
    }
  }

  async list(sessionId: string, path: string | undefined): Promise<AnyRecord> {
    const scope = await resolveFileScope(this.ctx, sessionId);
    return this.workspaceFiles().list(scope, workspacePath(path), AbortSignal.timeout(this.config.security.requestTimeoutMs));
  }

  async stat(sessionId: string, path: string): Promise<AnyRecord> {
    const scope = await resolveFileScope(this.ctx, sessionId);
    const result = await this.workspaceFiles().stat(
      scope,
      workspacePath(path),
      AbortSignal.timeout(this.config.security.requestTimeoutMs),
    );
    // The phone needs the session root to turn a file into a local WebView
    // asset URL; `absolutePath` alone cannot be scoped safely.
    return { ...(result ?? {}), workspaceRoot: scope.workspaceRoot };
  }

  async read(sessionId: string, path: string, offset: number | undefined, limit: number | undefined): Promise<AnyRecord> {
    const scope = await resolveFileScope(this.ctx, sessionId);
    return this.workspaceFiles().read(
      scope,
      workspacePath(path),
      {
        offset: Math.max(1, Number(offset) || 1),
        limit: Math.min(Math.max(Number(limit) || 200, 1), 2000),
      },
      AbortSignal.timeout(this.config.security.requestTimeoutMs),
    );
  }

  async readBytes(sessionId: string, path: string, offset = 0, length = 262144): Promise<AnyRecord> {
    const scope = await resolveFileScope(this.ctx, sessionId);
    const result = await this.workspaceFiles().readBytes(
      scope,
      workspacePath(path),
      { range: { offset: Math.max(0, Number(offset) || 0), length: Math.min(Math.max(Number(length) || 262144, 1), 1048576) } },
      AbortSignal.timeout(this.config.security.requestTimeoutMs),
    );
    return result;
  }

  startDownload(sessionId: string, path: string): Promise<AnyRecord> {
    this.sweepStale();
    return this.stat(sessionId, path).then((stat) => {
      const downloadId = randomId('dl');
      const name = path.split(/[\\/]/).filter(Boolean).pop() ?? path;
      const size = Number(stat?.bytes) || 0;
      this.downloads.set(downloadId, {
        sessionId,
        path,
        size,
        name,
        lastTouchMs: Date.now(),
      });
      return { downloadId, name, size, absolutePath: stat?.absolutePath };
    });
  }

  async downloadChunk(downloadId: string, offset: number, length: number): Promise<AnyRecord> {
    this.sweepStale();
    const state = this.downloads.get(downloadId);
    if (!state) throw new RpcError('NOT_FOUND', '下载任务不存在或已过期');
    state.lastTouchMs = Date.now();
    const result = await this.readBytes(state.sessionId, state.path, offset, length);
    const data = base64Of(result?.data);
    const eof = result?.eof === true;
    // The App has the final chunk; no explicit cancel arrives on success.
    if (eof) this.downloads.delete(downloadId);
    return {
      downloadId,
      offset: Number(result?.offset) || 0,
      data,
      eof,
      size: Number(result?.bytes) || state.size,
    };
  }

  cancelDownload(downloadId: string): boolean {
    return this.downloads.delete(downloadId);
  }

  startUpload(
    sessionId: string,
    name: string,
    declaredSize: number,
    mediaType?: string,
  ): AnyRecord {
    this.sweepStale();
    const uploadId = randomId('up');
    const normalizedType =
      typeof mediaType === 'string' && mediaType.length <= 64
        ? mediaType.trim().toLowerCase()
        : undefined;
    this.uploads.set(uploadId, {
      sessionId,
      name: name || 'upload.bin',
      chunks: [],
      size: 0,
      declaredSize: Math.max(0, Number(declaredSize) || 0),
      ...(normalizedType ? { mediaType: normalizedType } : {}),
      lastTouchMs: Date.now(),
    });
    return { uploadId };
  }

  appendUpload(uploadId: string, dataBase64: string): AnyRecord {
    this.sweepStale();
    const state = this.uploads.get(uploadId);
    if (!state) throw new RpcError('NOT_FOUND', '上传任务不存在或已过期');
    state.lastTouchMs = Date.now();
    const chunk = Buffer.from(String(dataBase64 ?? ''), 'base64');
    if (state.size + chunk.length > this.config.limits.maxUploadBytes) {
      this.uploads.delete(uploadId);
      throw new RpcError('FILE_TOO_LARGE', `文件超过 ${this.config.limits.maxUploadBytes} 字节上限`);
    }
    state.chunks.push(chunk);
    state.size += chunk.length;
    return { uploadId, received: state.size };
  }

  async finishUpload(uploadId: string): Promise<AnyRecord> {
    this.sweepStale();
    const state = this.uploads.get(uploadId);
    if (!state) throw new RpcError('NOT_FOUND', '上传任务不存在或已过期');
    this.uploads.delete(uploadId);
    if (state.declaredSize > 0 && state.size !== state.declaredSize) {
      this.log('warn', `上传大小不一致: ${state.size}/${state.declaredSize}`);
    }
    // Images go straight from the concatenated bytes into the Host stream; the
    // old base64 round-trip doubled peak memory for large photos.
    const bytes = Buffer.concat(state.chunks);
    const uploads = service<AnyRecord>(this.ctx, 'fileUploads');
    const timeout = AbortSignal.timeout(
      Math.max(this.config.security.requestTimeoutMs, 60000),
    );
    let result: AnyRecord;
    try {
      if (state.mediaType?.startsWith('image/')) {
        // The Host validates and normalizes prompt images; the receipt then
        // resolves as an image content part during prompt admission.
        const stream = new ReadableStream<Uint8Array>({
          start(controller) {
            controller.enqueue(bytes);
            controller.close();
          },
        });
        result = await uploads.uploadImageStream({
          sessionId: state.sessionId,
          data: stream,
          mediaType: state.mediaType,
          name: state.name,
          signal: timeout,
        });
      } else {
        const agent = await resolveAgent(this.ctx, state.sessionId);
        result = await uploads.upload(agent, { data: bytes.toString('base64'), name: state.name }, timeout);
      }
    } catch (error) {
      const cause = (error as AnyRecord)?.cause;
      const code = typeof cause?.code === 'string' ? ` [${cause.code}]` : '';
      const message = error instanceof Error ? error.message : String(error);
      throw new RpcError('UPLOAD_FAILED', `${message}${code}`);
    }
    return { ...result, name: state.name, size: state.size };
  }

  cancelUpload(uploadId: string): boolean {
    return this.uploads.delete(uploadId);
  }
}
