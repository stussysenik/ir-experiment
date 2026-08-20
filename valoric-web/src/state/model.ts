// Initial model factory
import type { AppModel } from './tea';
import type { IRDocument } from './ir';

export const defaultIRTheme: IRDocument['theme'] = {
  palette: {
    bg: '#f3e4cf',
    surface: '#f8efe2',
    primary: '#8c3b2e',
    accent: '#c9a227',
    text: '#3a2a20',
    muted: '#a98f76',
  },
  typography: {
    titleFont: '"Futura", "Century Gothic", sans-serif',
    bodyFont: 'Georgia, serif',
    scale: 1,
  },
  shape: {
    radius: '10px',
    borderWidth: '2px',
  },
  motion: {
    transition: '220ms cubic-bezier(0.2, 0.8, 0.2, 1)',
    confetti: true,
  },
  voice: {
    missedMeal: 'Tesoro, the mushrooms were waiting… they cried a little.',
    cooked: 'Bravo!',
    groceryHeader: 'Even in the Grand Budapest pantry, one must have eggs.',
  },
};

export function createInitialModel(): AppModel {
  return {
    themeMode: 'dark',
    irTheme: defaultIRTheme,
    currentIR: null,
    currentScreen: '',
    store: {},
    messages: [],
    chatInput: '',
    isGenerating: false,
    versions: [],
    currentVersionId: null,
    sidebarOpen: true,
    activePanel: 'chat',
    selectedNodeId: null,
    diffFromVersionId: null,
    diffToVersionId: null,
    diffEntries: [],
    provider: 'cerebras',
    scope: 'full',
  };
}
