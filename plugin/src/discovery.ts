/** mDNS advertisement for LAN discovery. */
import { Bonjour } from 'bonjour-service';
import type { GatewayConfig } from './config.js';

export interface DiscoveryInfo {
  id: string;
  name: string;
  port: number;
  fingerprint: string;
  path: string;
}

export class Discovery {
  private bonjour: Bonjour | null = null;
  private service: { stop?: (callback?: () => void) => void } | null = null;

  constructor(private readonly config: GatewayConfig) {}

  start(info: DiscoveryInfo): void {
    if (!this.config.discovery.enabled) return;
    try {
      this.bonjour = new Bonjour();
      this.service = this.bonjour.publish({
        name: info.name,
        type: this.config.discovery.serviceType,
        protocol: 'tcp',
        port: info.port,
        txt: {
          v: '1',
          id: info.id,
          name: info.name,
          fp: info.fingerprint,
          path: info.path,
        },
      }) as unknown as { stop?: (callback?: () => void) => void };
    } catch {
      this.stop();
    }
  }

  stop(): void {
    try {
      this.service?.stop?.();
    } catch {
      // ignore
    }
    this.service = null;
    try {
      this.bonjour?.destroy();
    } catch {
      // ignore
    }
    this.bonjour = null;
  }
}
