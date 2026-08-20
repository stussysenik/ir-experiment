// IR renderer — walks the IR tree and produces React elements
// This is the TypeScript port of the Nim DOM renderer

import React from 'react';
import type {
  IRDocument,
  IRNode,
  Screen,
  BindableString,
  Action,
  Theme,
} from '../types/ir';

interface RendererProps {
  ir: IRDocument;
  store: Record<string, any>;
  onAction: (action: Action) => void;
  onScreenChange: (screenId: string) => void;
  selectedNodeId?: string | null;
  onSelectNode?: (nodeId: string | null) => void;
}

// Resolve a bindable value against the store
function resolveBindable(value: BindableString, store: Record<string, any>): string {
  if (typeof value === 'string') return value;
  if ('$bind' in value) return String(getPath(store, value.$bind) ?? '');
  if ('$copy' in value) return `[copy:${value.$copy}]`;
  return '';
}

function getPath(obj: Record<string, any>, path: string): any {
  const keys = parsePath(path);
  let current: any = obj;
  for (const key of keys) {
    if (current === undefined || current === null) return undefined;
    current = current[key];
  }
  return current;
}

function parsePath(path: string): string[] {
  const keys: string[] = [];
  const re = /([^.[]+)|\[(\d+)\]/g;
  let match: RegExpExecArray | null;
  while ((match = re.exec(path)) !== null) {
    keys.push(match[1] ?? match[2]);
  }
  return keys;
}

// Apply theme as CSS custom properties
export function themeToCSSVars(theme: Theme): Record<string, string> {
  return {
    '--ir-bg': theme.palette.bg,
    '--ir-surface': theme.palette.surface,
    '--ir-primary': theme.palette.primary,
    '--ir-accent': theme.palette.accent,
    '--ir-text': theme.palette.text,
    '--ir-muted': theme.palette.muted,
    '--ir-title-font': theme.typography.titleFont,
    '--ir-body-font': theme.typography.bodyFont,
    '--ir-radius': theme.shape.radius,
    '--ir-border-width': theme.shape.borderWidth,
    '--ir-transition': theme.motion.transition,
  };
}

// Main renderer component
export function IRRenderer({
  ir,
  store,
  onAction,
  onScreenChange,
  selectedNodeId,
  onSelectNode,
}: RendererProps): React.ReactElement | null {
  const screen = ir.screens.find((s) => s.id === ir.entry) ?? ir.screens[0];
  if (!screen) return null;

  return (
    <div className="ir-screen" style={themeToCSSVars(ir.theme)}>
      {renderNode(screen.root, store, onAction, onScreenChange, selectedNodeId, onSelectNode)}
    </div>
  );
}

// Recursively render an IR node
function renderNode(
  node: IRNode,
  store: Record<string, any>,
  onAction: (action: Action) => void,
  onScreenChange: (screenId: string) => void,
  selectedNodeId?: string | null,
  onSelectNode?: (nodeId: string | null) => void,
): React.ReactElement {
  const isSelected = node.id && node.id === selectedNodeId;
  const nodeProps: React.HTMLAttributes<HTMLElement> & { ['data-node-id']?: string } = {
    'data-node-id': node.id,
    onClick: (e: React.MouseEvent) => {
      if (node.id && onSelectNode) {
        e.stopPropagation();
        onSelectNode(node.id);
      }
    },
    className: isSelected ? 'ir-node ir-node--selected' : 'ir-node',
  };

  switch (node.type) {
    case 'stack':
      return (
        <div
          {...nodeProps}
          className={`ir-stack ir-stack--${node.direction} ${isSelected ? 'ir-node--selected' : ''}`}
          style={{
            gap: node.gap ? `${node.gap}px` : undefined,
            alignItems: node.align,
          }}
        >
          {node.children.map((child, i) => (
            <React.Fragment key={child.id ?? i}>
              {renderNode(child, store, onAction, onScreenChange, selectedNodeId, onSelectNode)}
            </React.Fragment>
          ))}
        </div>
      );

    case 'grid':
      return (
        <div
          {...nodeProps}
          className={`ir-grid ${isSelected ? 'ir-node--selected' : ''}`}
          style={{
            gridTemplateColumns: `repeat(${node.columns}, 1fr)`,
            gap: node.gap ? `${node.gap}px` : undefined,
          }}
        >
          {node.children.map((child, i) => (
            <React.Fragment key={child.id ?? i}>
              {renderNode(child, store, onAction, onScreenChange, selectedNodeId, onSelectNode)}
            </React.Fragment>
          ))}
        </div>
      );

    case 'text':
      return (
        <span
          {...nodeProps}
          className={`ir-text ir-text--${node.variant ?? 'body'} ${isSelected ? 'ir-node--selected' : ''}`}
        >
          {resolveBindable(node.value, store)}
        </span>
      );

    case 'image':
      return (
        <img
          {...nodeProps}
          className={`ir-image ${isSelected ? 'ir-node--selected' : ''}`}
          src={resolveBindable(node.src, store)}
          alt={resolveBindable(node.alt, store)}
        />
      );

    case 'button':
      return (
        <button
          {...nodeProps}
          className={`ir-button ${isSelected ? 'ir-node--selected' : ''}`}
          onClick={(e) => {
            e.stopPropagation();
            node.onTap.forEach(onAction);
          }}
        >
          {resolveBindable(node.label, store)}
        </button>
      );

    case 'input':
      return (
        <input
          {...nodeProps}
          className={`ir-input ${isSelected ? 'ir-node--selected' : ''}`}
          value={getPath(store, node.bind) ?? ''}
          placeholder={node.placeholder}
          onChange={(e) => {
            // This would dispatch a set action in the full implementation
          }}
        />
      );

    case 'list': {
      const items = getPath(store, node.source) ?? [];
      return (
        <div {...nodeProps} className={`ir-list ${isSelected ? 'ir-node--selected' : ''}`}>
          {Array.isArray(items) &&
            items.map((item: any, i: number) => {
              const itemStore = { ...store, $item: item, $index: i };
              return (
                <div key={i} className="ir-list-item">
                  {renderNode(node.item, itemStore, onAction, onScreenChange, selectedNodeId, onSelectNode)}
                </div>
              );
            })}
        </div>
      );
    }

    case 'conditional': {
      const condResult = evaluateCondition(node.if, store);
      if (condResult) {
        return renderNode(node.then, store, onAction, onScreenChange, selectedNodeId, onSelectNode);
      } else if (node.else) {
        return renderNode(node.else, store, onAction, onScreenChange, selectedNodeId, onSelectNode);
      }
      return <></>;
    }

    case 'spacer':
      return (
        <div
          {...nodeProps}
          className={`ir-spacer ${isSelected ? 'ir-node--selected' : ''}`}
          style={{ height: node.size ? `${node.size}px` : '16px' }}
        />
      );

    default:
      return <></>;
  }
}

function evaluateCondition(
  cond: { path: string; op: string; value?: any },
  store: Record<string, any>,
): boolean {
  const actual = getPath(store, cond.path);
  const expected = cond.value;
  switch (cond.op) {
    case 'eq':
      return actual === expected;
    case 'neq':
      return actual !== expected;
    case 'gt':
      return actual > expected;
    case 'lt':
      return actual < expected;
    case 'truthy':
      return !!actual;
    case 'falsy':
      return !actual;
    default:
      return false;
  }
}
