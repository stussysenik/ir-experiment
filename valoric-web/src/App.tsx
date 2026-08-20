// App.tsx — main entry, TEA state management
import React, { useReducer, useEffect, useCallback } from 'react';
import { update } from './state/update';
import { createInitialModel } from './state/model';
import type { AppModel, Msg } from './types/tea';
import { Sidebar } from './components/Sidebar';
import { ChatPanel } from './components/ChatPanel';
import { Preview } from './components/Preview';
import { Inspector } from './components/Inspector';
import { DiffView } from './components/DiffView';
import { Toolbar } from './components/Toolbar';
import { mockGenerate } from './gen/mock';
import './styles/app.css';

function App() {
  const [model, dispatch] = useReducer(update, undefined, createInitialModel);

  // Handle chat submit — trigger generation
  const handleChatSubmit = useCallback(() => {
    if (!model.chatInput.trim() || model.isGenerating) return;
    const prompt = model.chatInput.trim();
    dispatch({ type: 'CHAT_SUBMIT' });
    dispatch({ type: 'GENERATE_START' });

    mockGenerate(prompt, model.currentIR)
      .then((ir) => {
        dispatch({ type: 'GENERATE_SUCCESS', ir, prompt });
      })
      .catch((err) => {
        dispatch({ type: 'GENERATE_ERROR', error: String(err) });
      });
  }, [model.chatInput, model.isGenerating, model.currentIR]);

  // Handle action from Nim renderer
  const handleAction = useCallback((action: any) => {
    switch (action.do) {
      case 'set':
        dispatch({ type: 'UPDATE_STORE', path: action.path, value: action.value });
        break;
      case 'toggle':
        // Would need to read current value first
        break;
      case 'navigate':
        dispatch({ type: 'SET_SCREEN', screenId: action.screen });
        break;
      // ... other actions
    }
  }, []);

  const handleScreenChange = useCallback((screenId: string) => {
    dispatch({ type: 'SET_SCREEN', screenId });
  }, []);

  return (
    <div className="valoric-app">
      <Toolbar model={model} dispatch={dispatch} />
      <div className="valoric-body">
        {model.sidebarOpen && <Sidebar model={model} dispatch={dispatch} />}
        <main className="valoric-main">
          {model.activePanel === 'chat' && (
            <ChatPanel model={model} dispatch={dispatch} onSubmit={handleChatSubmit} />
          )}
          {model.activePanel === 'preview' && (
            <Preview
              ir={model.currentIR}
              store={model.store}
              onAction={handleAction}
              onScreenChange={handleScreenChange}
            />
          )}
          {model.activePanel === 'inspector' && (
            <Inspector model={model} dispatch={dispatch} />
          )}
          {model.activePanel === 'history' && (
            <DiffView model={model} dispatch={dispatch} />
          )}
        </main>
      </div>
    </div>
  );
}

export default App;
