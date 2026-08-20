// src/components/DiffView.tsx — version history & diff
import React from 'react';
import type { AppModel, Msg } from '../types/tea';

interface Props {
  model: AppModel;
  dispatch: React.Dispatch<Msg>;
}

export function DiffView({ model, dispatch }: Props) {
  const { versions, diffFromVersionId, diffToVersionId, diffEntries } = model;

  if (versions.length === 0) {
    return (
      <div className="diff-view diff-view--empty">
        <div className="diff-empty-content">
          <div className="diff-empty-icon">⏱</div>
          <h3>No history yet</h3>
          <p>Generate apps to build your version graph.</p>
        </div>
      </div>
    );
  }

  return (
    <div className="diff-view">
      <div className="diff-header">
        <h3>Version Graph</h3>
        <span className="diff-count">{versions.length} versions</span>
      </div>

      <div className="diff-timeline">
        {versions.map((version, i) => (
          <div
            key={version.id}
            className={`timeline-node ${model.currentVersionId === version.id ? 'active' : ''}`}
          >
            <div className="timeline-connector">
              <div className={`timeline-dot timeline-dot--${version.mode}`} />
              {i < versions.length - 1 && <div className="timeline-line" />}
            </div>
            <div className="timeline-content">
              <div className="timeline-prompt">{version.prompt}</div>
              <div className="timeline-meta">
                <span className={`mode-badge mode-badge--${version.mode}`}>{version.mode}</span>
                <span className="timeline-time">
                  {new Date(version.timestamp).toLocaleTimeString()}
                </span>
              </div>
              <div className="timeline-actions">
                <button
                  className="timeline-action"
                  onClick={() => dispatch({ type: 'CHECKOUT_VERSION', versionId: version.id })}
                >
                  checkout
                </button>
                <button
                  className="timeline-action"
                  onClick={() => dispatch({ type: 'SET_DIFF_FROM', versionId: version.id })}
                >
                  diff from
                </button>
                <button
                  className="timeline-action"
                  onClick={() => dispatch({ type: 'SET_DIFF_TO', versionId: version.id })}
                >
                  diff to
                </button>
              </div>
            </div>
          </div>
        ))}
      </div>

      {diffFromVersionId && diffToVersionId && (
        <div className="diff-result">
          <div className="diff-result-header">
            <h4>Diff</h4>
            <button
              className="diff-compute"
              onClick={() => dispatch({ type: 'COMPUTE_DIFF' })}
            >
              compute
            </button>
          </div>
          {diffEntries.length > 0 ? (
            <div className="diff-entries">
              {diffEntries.map((entry, i) => (
                <div key={i} className={`diff-entry diff-entry--${entry.type}`}>
                  <span className="diff-entry-path">{entry.path}</span>
                  <span className="diff-entry-type">{entry.type}</span>
                  {entry.type === 'changed' && (
                    <span className="diff-entry-values">
                      {JSON.stringify(entry.oldValue)} → {JSON.stringify(entry.newValue)}
                    </span>
                  )}
                </div>
              ))}
            </div>
          ) : (
            <p className="diff-no-changes">No differences computed yet.</p>
          )}
        </div>
      )}
    </div>
  );
}
