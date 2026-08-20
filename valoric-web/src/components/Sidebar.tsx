// src/components/Sidebar.tsx — app structure tree
import React from 'react';
import type { AppModel, Msg } from '../types/tea';

interface Props {
  model: AppModel;
  dispatch: React.Dispatch<Msg>;
}

export function Sidebar({ model, dispatch }: Props) {
  const ir = model.currentIR;

  return (
    <aside className="sidebar">
      <div className="sidebar-header">
        <div className="sidebar-logo">
          <span className="logo-icon">◆</span>
          <span className="logo-text">valoric</span>
        </div>
      </div>

      <nav className="sidebar-nav">
        <button
          className={`nav-item ${model.activePanel === 'chat' ? 'active' : ''}`}
          onClick={() => dispatch({ type: 'SET_ACTIVE_PANEL', panel: 'chat' })}
        >
          <span className="nav-icon">💬</span>
          <span>Chat</span>
        </button>
        <button
          className={`nav-item ${model.activePanel === 'preview' ? 'active' : ''}`}
          onClick={() => dispatch({ type: 'SET_ACTIVE_PANEL', panel: 'preview' })}
        >
          <span className="nav-icon">▶</span>
          <span>Preview</span>
        </button>
        <button
          className={`nav-item ${model.activePanel === 'inspector' ? 'active' : ''}`}
          onClick={() => dispatch({ type: 'SET_ACTIVE_PANEL', panel: 'inspector' })}
        >
          <span className="nav-icon">🔍</span>
          <span>Inspector</span>
        </button>
        <button
          className={`nav-item ${model.activePanel === 'history' ? 'active' : ''}`}
          onClick={() => dispatch({ type: 'SET_ACTIVE_PANEL', panel: 'history' })}
        >
          <span className="nav-icon">⏱</span>
          <span>History</span>
        </button>
      </nav>

      {ir && (
        <div className="sidebar-structure">
          <div className="structure-section">
            <h4>Screens</h4>
            {ir.screens.map((screen) => (
              <button
                key={screen.id}
                className={`structure-item ${model.currentScreen === screen.id ? 'active' : ''}`}
                onClick={() => dispatch({ type: 'SET_SCREEN', screenId: screen.id })}
              >
                {screen.id}
              </button>
            ))}
          </div>

          {ir.intents && Object.keys(ir.intents).length > 0 && (
            <div className="structure-section">
              <h4>Intents</h4>
              {Object.entries(ir.intents).map(([id, intent]) => (
                <div key={id} className="structure-item structure-item--intent">
                  <span className="intent-icon">⚡</span>
                  <span>{intent.title}</span>
                </div>
              ))}
            </div>
          )}

          <div className="structure-section">
            <h4>State</h4>
            <div className="structure-item structure-item--code">
              <pre>{JSON.stringify(ir.state, null, 2)}</pre>
            </div>
          </div>
        </div>
      )}

      <div className="sidebar-footer">
        <div className="provider-badge">
          <span className="provider-dot" />
          {model.provider}
        </div>
      </div>
    </aside>
  );
}
