// src/components/Inspector.tsx — IR structure inspector
import React from 'react';
import type { AppModel, Msg } from '../types/tea';

interface Props {
  model: AppModel;
  dispatch: React.Dispatch<Msg>;
}

export function Inspector({ model, dispatch }: Props) {
  const ir = model.currentIR;

  if (!ir) {
    return (
      <div className="inspector inspector--empty">
        <p>No IR document loaded.</p>
      </div>
    );
  }

  return (
    <div className="inspector">
      <div className="inspector-section">
        <h4>Meta</h4>
        <dl className="inspector-dl">
          <dt>name</dt>
          <dd>{ir.meta.name}</dd>
          <dt>id</dt>
          <dd>{ir.meta.id}</dd>
          <dt>version</dt>
          <dd>{ir.irVersion}</dd>
        </dl>
      </div>

      <div className="inspector-section">
        <h4>Screens</h4>
        {ir.screens.map((screen) => (
          <div key={screen.id} className="inspector-item">
            <span className="inspector-item-label">{screen.id}</span>
            <span className="inspector-item-type">{screen.root.type}</span>
          </div>
        ))}
      </div>

      <div className="inspector-section">
        <h4>State</h4>
        <pre className="inspector-code">{JSON.stringify(ir.state, null, 2)}</pre>
      </div>

      {ir.derived && Object.keys(ir.derived).length > 0 && (
        <div className="inspector-section">
          <h4>Derived</h4>
          {Object.entries(ir.derived).map(([name, derived]) => (
            <div key={name} className="inspector-item">
              <span className="inspector-item-label">{name}</span>
              <span className="inspector-item-type">from {derived.from}</span>
            </div>
          ))}
        </div>
      )}

      {ir.intents && Object.keys(ir.intents).length > 0 && (
        <div className="inspector-section">
          <h4>Intents</h4>
          {Object.entries(ir.intents).map(([id, intent]) => (
            <div key={id} className="inspector-item inspector-item--intent">
              <div className="intent-title">{intent.title}</div>
              {intent.params && (
                <div className="intent-params">
                  {Object.entries(intent.params).map(([pname, param]) => (
                    <span key={pname} className="param-badge">
                      {pname}: {param.type}
                    </span>
                  ))}
                </div>
              )}
            </div>
          ))}
        </div>
      )}

      <div className="inspector-section">
        <h4>Theme</h4>
        <div className="theme-swatches">
          {Object.entries(ir.theme.palette).map(([name, color]) => (
            <div key={name} className="swatch">
              <div className="swatch-color" style={{ background: color }} />
              <span className="swatch-label">{name}</span>
            </div>
          ))}
        </div>
      </div>
    </div>
  );
}
