// src/components/Preview.tsx — IR preview using Nim renderer
import React, { useRef, useEffect } from 'react';
import type { IRDocument, Action } from '../types/ir';
import { mountIR, remountIR, setIRTheme, isNimReady } from '../ir/nim-bridge';
import { IRRenderer } from '../ir/renderer';

interface Props {
  ir: IRDocument | null;
  store: Record<string, any>;
  onAction: (action: Action) => void;
  onScreenChange: (screenId: string) => void;
}

export function Preview({ ir, store, onAction, onScreenChange }: Props) {
  const containerRef = useRef<HTMLDivElement>(null);
  const isMounted = useRef(false);

  useEffect(() => {
    if (!ir) return;

    // Try Nim renderer first
    if (isNimReady()) {
      if (isMounted.current) {
        remountIR(ir);
      } else {
        mountIR(ir);
        isMounted.current = true;
      }
    }
  }, [ir]);

  useEffect(() => {
    if (!ir) return;
    if (isNimReady()) {
      setIRTheme(ir.theme);
    }
  }, [ir?.theme]);

  if (!ir) {
    return (
      <div className="preview preview--empty">
        <div className="preview-empty-content">
          <div className="preview-empty-icon">◆</div>
          <h3>No app yet</h3>
          <p>Generate an app from the chat panel to see it here.</p>
        </div>
      </div>
    );
  }

  return (
    <div className="preview">
      <div className="preview-toolbar">
        <span className="preview-app-name">{ir.meta.name}</span>
        <span className="preview-screen">{ir.entry}</span>
      </div>
      <div className="preview-canvas">
        {/* If Nim is ready, it renders into this container */}
        {isNimReady() ? (
          <div ref={containerRef} className="nim-container" id="nim-root" />
        ) : (
          // Fallback: TS renderer
          <IRRenderer
            ir={ir}
            store={store}
            onAction={onAction}
            onScreenChange={onScreenChange}
          />
        )}
      </div>
    </div>
  );
}
