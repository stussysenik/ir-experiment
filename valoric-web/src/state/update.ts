// TEA update function — pure reducer (Msg, Model) => Model
// Side effects are handled via a separate effects layer

import type { AppModel, Msg } from '../types/tea';
import { computeIRDiff } from '../ir/diff';

export function update(model: AppModel, msg: Msg): AppModel {
  switch (msg.type) {
    case 'THEME_TOGGLE':
      return { ...model, themeMode: model.themeMode === 'dark' ? 'light' : 'dark' };

    case 'SET_THEME':
      return { ...model, themeMode: msg.mode };

    case 'SET_IR_THEME':
      return {
        ...model,
        irTheme: msg.theme,
        currentIR: model.currentIR
          ? { ...model.currentIR, theme: msg.theme }
          : model.currentIR,
      };

    case 'SET_CURRENT_IR':
      return { ...model, currentIR: msg.ir, currentScreen: msg.ir.entry };

    case 'MOUNT_NEW_IR': {
      const newStore = { ...msg.ir.state };
      return {
        ...model,
        currentIR: msg.ir,
        currentScreen: msg.ir.entry,
        store: newStore,
        isGenerating: false,
      };
    }

    case 'REMOUNT_IR': {
      // State-preserving morph: carry forward overlapping top-level state keys
      const oldStore = model.store;
      const newIRStore = msg.ir.state;
      const mergedStore = { ...newIRStore };
      for (const key of Object.keys(newIRStore)) {
        if (key in oldStore) {
          mergedStore[key] = oldStore[key];
        }
      }
      return {
        ...model,
        currentIR: msg.ir,
        currentScreen: msg.ir.entry,
        store: mergedStore,
        isGenerating: false,
      };
    }

    case 'SET_SCREEN':
      return { ...model, currentScreen: msg.screenId };

    case 'UPDATE_STORE':
      return {
        ...model,
        store: setPath(model.store, msg.path, msg.value),
      };

    case 'SET_STORE':
      return { ...model, store: msg.store };

    case 'CHAT_INPUT':
      return { ...model, chatInput: msg.value };

    case 'CHAT_SUBMIT': {
      if (!model.chatInput.trim()) return model;
      const userMsg = model.chatInput.trim();
      return {
        ...model,
        chatInput: '',
        messages: [
          ...model.messages,
          {
            id: crypto.randomUUID(),
            role: 'user',
            content: userMsg,
            timestamp: Date.now(),
          },
        ],
        isGenerating: true,
      };
    }

    case 'CHAT_ADD_MESSAGE':
      return { ...model, messages: [...model.messages, msg.message] };

    case 'CHAT_CLEAR':
      return { ...model, messages: [] };

    case 'GENERATE_START':
      return { ...model, isGenerating: true };

    case 'GENERATE_SUCCESS': {
      const versionId = crypto.randomUUID();
      const version = {
        id: versionId,
        parentId: model.currentVersionId,
        prompt: msg.prompt,
        ir: msg.ir,
        timestamp: Date.now(),
        mode: model.currentIR ? ('morph' as const) : ('new' as const),
      };
      return {
        ...model,
        currentIR: msg.ir,
        currentScreen: msg.ir.entry,
        store: { ...msg.ir.state },
        isGenerating: false,
        versions: [...model.versions, version],
        currentVersionId: versionId,
        messages: [
          ...model.messages,
          {
            id: crypto.randomUUID(),
            role: 'assistant',
            content: `Generated "${msg.meta.name}". You can iterate by describing changes.`,
            timestamp: Date.now(),
            ir: msg.ir,
          },
        ],
      };
    }

    case 'GENERATE_ERROR':
      return {
        ...model,
        isGenerating: false,
        messages: [
          ...model.messages,
          {
            id: crypto.randomUUID(),
            role: 'assistant',
            content: `Error: ${msg.error}`,
            timestamp: Date.now(),
          },
        ],
      };

    case 'GENERATE_CANCEL':
      return { ...model, isGenerating: false };

    case 'ADD_VERSION':
      return {
        ...model,
        versions: [...model.versions, msg.version],
        currentVersionId: msg.version.id,
      };

    case 'CHECKOUT_VERSION': {
      const version = model.versions.find((v) => v.id === msg.versionId);
      if (!version) return model;
      return {
        ...model,
        currentIR: version.ir,
        currentScreen: version.ir.entry,
        store: { ...version.ir.state },
        currentVersionId: msg.versionId,
      };
    }

    case 'SET_SIDEBAR':
      return { ...model, sidebarOpen: msg.open };

    case 'SET_ACTIVE_PANEL':
      return { ...model, activePanel: msg.panel };

    case 'SELECT_NODE':
      return { ...model, selectedNodeId: msg.nodeId };

    case 'SET_DIFF_FROM':
      return { ...model, diffFromVersionId: msg.versionId };

    case 'SET_DIFF_TO':
      return { ...model, diffToVersionId: msg.versionId };

    case 'COMPUTE_DIFF': {
      if (!model.diffFromVersionId || !model.diffToVersionId) return model;
      const from = model.versions.find((v) => v.id === model.diffFromVersionId);
      const to = model.versions.find((v) => v.id === model.diffToVersionId);
      if (!from || !to) return model;
      const entries = computeIRDiff(from.ir, to.ir);
      return { ...model, diffEntries: entries };
    }

    case 'SET_PROVIDER':
      return { ...model, provider: msg.provider };

    case 'SET_SCOPE':
      return { ...model, scope: msg.scope };

    default:
      return model;
  }
}

// Helper: set a value at a dot/bracket path
function setPath(obj: Record<string, any>, path: string, value: any): Record<string, any> {
  const result = { ...obj };
  const keys = parsePathPath(path);
  let current: any = result;
  for (let i = 0; i < keys.length - 1; i++) {
    const key = keys[i];
    if (current[key] === undefined || current[key] === null) {
      current[key] = isNaN(Number(keys[i + 1])) ? {} : [];
    } else {
      current[key] = Array.isArray(current[key]) ? [...current[key]] : { ...current[key] };
    }
    current = current[key];
  }
  current[keys[keys.length - 1]] = value;
  return result;
}

function parsePathPath(path: string): string[] {
  const keys: string[] = [];
  const re = /([^.[]+)|\[(\d+)\]/g;
  let match: RegExpExecArray | null;
  while ((match = re.exec(path)) !== null) {
    keys.push(match[1] ?? match[2]);
  }
  return keys;
}
