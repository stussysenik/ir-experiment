// TEA (The Elm Architecture) — Model, Msg, Update
// Pattern: Model → dispatch Msg → update returns [newModel, Cmd] → View renders

import type { IRDocument } from './ir';

export type ThemeMode = 'light' | 'dark';

export interface ChatMessage {
  id: string;
  role: 'user' | 'assistant' | 'system';
  content: string;
  timestamp: number;
  ir?: IRDocument; // attached IR if this message produced one
}

export interface Version {
  id: string;
  parentId: string | null;
  prompt: string;
  ir: IRDocument;
  timestamp: number;
  mode: 'new' | 'morph';
}

export interface DiffEntry {
  path: string;
  type: 'added' | 'removed' | 'changed';
  oldValue?: any;
  newValue?: any;
}

export interface AppModel {
  // Theme
  themeMode: ThemeMode;
  irTheme: IRDocument['theme'];

  // Current IR document
  currentIR: IRDocument | null;
  currentScreen: string;
  store: Record<string, any>; // live state (mutated by actions)

  // Chat
  messages: ChatMessage[];
  chatInput: string;
  isGenerating: boolean;

  // Version history (edit graph)
  versions: Version[];
  currentVersionId: string | null;

  // UI state
  sidebarOpen: boolean;
  activePanel: 'chat' | 'preview' | 'inspector' | 'history';
  selectedNodeId: string | null;

  // Diff
  diffFromVersionId: string | null;
  diffToVersionId: string | null;
  diffEntries: DiffEntry[];

  // Generation settings
  provider: 'cerebras' | 'anthropic';
  scope: 'full' | 'screen' | 'component';
}

export type Msg =
  | { type: 'THEME_TOGGLE' }
  | { type: 'SET_THEME'; mode: ThemeMode }
  | { type: 'SET_IR_THEME'; theme: IRDocument['theme'] }
  | { type: 'SET_CURRENT_IR'; ir: IRDocument }
  | { type: 'MOUNT_NEW_IR'; ir: IRDocument }
  | { type: 'REMOUNT_IR'; ir: IRDocument }
  | { type: 'SET_SCREEN'; screenId: string }
  | { type: 'UPDATE_STORE'; path: string; value: any }
  | { type: 'SET_STORE'; store: Record<string, any> }
  | { type: 'CHAT_INPUT'; value: string }
  | { type: 'CHAT_SUBMIT' }
  | { type: 'CHAT_ADD_MESSAGE'; message: ChatMessage }
  | { type: 'CHAT_CLEAR' }
  | { type: 'GENERATE_START' }
  | { type: 'GENERATE_SUCCESS'; ir: IRDocument; prompt: string }
  | { type: 'GENERATE_ERROR'; error: string }
  | { type: 'GENERATE_CANCEL' }
  | { type: 'ADD_VERSION'; version: Version }
  | { type: 'CHECKOUT_VERSION'; versionId: string }
  | { type: 'SET_SIDEBAR'; open: boolean }
  | { type: 'SET_ACTIVE_PANEL'; panel: AppModel['activePanel'] }
  | { type: 'SELECT_NODE'; nodeId: string | null }
  | { type: 'SET_DIFF_FROM'; versionId: string | null }
  | { type: 'SET_DIFF_TO'; versionId: string | null }
  | { type: 'COMPUTE_DIFF' }
  | { type: 'SET_PROVIDER'; provider: 'cerebras' | 'anthropic' }
  | { type: 'SET_SCOPE'; scope: 'full' | 'screen' | 'component' };
