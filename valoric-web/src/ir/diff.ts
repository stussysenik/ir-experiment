// IR structural diff — compute changes between two IR documents
import type { IRDocument, DiffEntry } from '../types/ir';

export function computeIRDiff(oldIR: IRDocument, newIR: IRDocument): DiffEntry[] {
  const entries: DiffEntry[] = [];
  diffValue('$', oldIR, newIR, entries);
  return entries;
}

function diffValue(path: string, oldVal: any, newVal: any, entries: DiffEntry[]): void {
  if (oldVal === newVal) return;

  if (typeof oldVal !== typeof newVal || oldVal === null || newVal === null) {
    entries.push({ path, type: 'changed', oldValue: oldVal, newValue: newVal });
    return;
  }

  if (Array.isArray(oldVal) && Array.isArray(newVal)) {
    const max = Math.max(oldVal.length, newVal.length);
    for (let i = 0; i < max; i++) {
      const childPath = `${path}[${i}]`;
      if (i >= oldVal.length) {
        entries.push({ path: childPath, type: 'added', newValue: newVal[i] });
      } else if (i >= newVal.length) {
        entries.push({ path: childPath, type: 'removed', oldValue: oldVal[i] });
      } else {
        diffValue(childPath, oldVal[i], newVal[i], entries);
      }
    }
    return;
  }

  if (typeof oldVal === 'object' && typeof newVal === 'object') {
    const keys = new Set([...Object.keys(oldVal), ...Object.keys(newVal)]);
    for (const key of keys) {
      const childPath = `${path}.${key}`;
      if (!(key in oldVal)) {
        entries.push({ path: childPath, type: 'added', newValue: newVal[key] });
      } else if (!(key in newVal)) {
        entries.push({ path: childPath, type: 'removed', oldValue: oldVal[key] });
      } else {
        diffValue(childPath, oldVal[key], newVal[key], entries);
      }
    }
    return;
  }

  if (oldVal !== newVal) {
    entries.push({ path, type: 'changed', oldValue: oldVal, newValue: newVal });
  }
}
