// Nim bridge — TypeScript wrapper around the Nim-compiled IR renderer
// The Nim core exposes: window.__mountIR, __remountIR, __setTheme, __runIntent, etc.

import type { IRDocument, Action } from '../types/ir';

declare global {
  interface Window {
    __ready?: boolean;
    __mountIR?: (json: string) => void;
    __remountIR?: (json: string) => void;
    __setTheme?: (json: string) => void;
    __applyState?: (json: string) => void;
    __applyRev?: (rev: number) => void;
    __runIntent?: (id: string, argsJson: string) => string;
    __genEvent?: (event: string) => void;
    __timeline?: (event: string) => void;
  }
}

export function isNimReady(): boolean {
  return window.__ready === true;
}

export function mountIR(ir: IRDocument): void {
  if (window.__mountIR) {
    window.__mountIR(JSON.stringify(ir));
  }
}

export function remountIR(ir: IRDocument): void {
  if (window.__remountIR) {
    window.__remountIR(JSON.stringify(ir));
  }
}

export function setIRTheme(theme: IRDocument['theme']): void {
  if (window.__setTheme) {
    window.__setTheme(JSON.stringify(theme));
  }
}

export function runIntent(id: string, args: Record<string, any>): string {
  if (window.__runIntent) {
    return window.__runIntent(id, JSON.stringify(args));
  }
  return '';
}

// Wait for Nim core to be ready
export function waitForNim(timeoutMs: number = 5000): Promise<boolean> {
  return new Promise((resolve) => {
    if (window.__ready) {
      resolve(true);
      return;
    }
    const start = Date.now();
    const check = () => {
      if (window.__ready) {
        resolve(true);
      } else if (Date.now() - start > timeoutMs) {
        resolve(false);
      } else {
        setTimeout(check, 50);
      }
    };
    check();
  });
}
