// src/components/ChatPanel.tsx — AI chat interface
import React, { useRef, useEffect } from 'react';
import type { AppModel, Msg } from '../types/tea';

interface Props {
  model: AppModel;
  dispatch: React.Dispatch<Msg>;
  onSubmit: () => void;
}

export function ChatPanel({ model, dispatch, onSubmit }: Props) {
  const messagesEndRef = useRef<HTMLDivElement>(null);
  const inputRef = useRef<HTMLTextAreaElement>(null);

  useEffect(() => {
    messagesEndRef.current?.scrollIntoView({ behavior: 'smooth' });
  }, [model.messages]);

  const handleKeyDown = (e: React.KeyboardEvent) => {
    if (e.key === 'Enter' && !e.shiftKey) {
      e.preventDefault();
      onSubmit();
    }
  };

  return (
    <div className="chat-panel">
      <div className="chat-messages">
        {model.messages.length === 0 && (
          <div className="chat-empty">
            <div className="chat-empty-icon">◆</div>
            <h3>valoric</h3>
            <p>Describe the app you want to build.</p>
            <div className="chat-suggestions">
              <button
                className="suggestion-chip"
                onClick={() => {
                  dispatch({ type: 'CHAT_INPUT', value: 'a habit tracker with streaks' });
                }}
              >
                habit tracker
              </button>
              <button
                className="suggestion-chip"
                onClick={() => {
                  dispatch({ type: 'CHAT_INPUT', value: 'a meal planner for the week' });
                }}
              >
                meal planner
              </button>
              <button
                className="suggestion-chip"
                onClick={() => {
                  dispatch({ type: 'CHAT_INPUT', value: 'a reading list with progress' });
                }}
              >
                reading list
              </button>
            </div>
          </div>
        )}

        {model.messages.map((msg) => (
          <div key={msg.id} className={`chat-message chat-message--${msg.role}`}>
            <div className="chat-message-avatar">
              {msg.role === 'user' ? 'U' : '◆'}
            </div>
            <div className="chat-message-content">
              <p>{msg.content}</p>
              {msg.ir && (
                <div className="chat-message-ir">
                  <span className="ir-badge">{msg.ir.meta.name}</span>
                </div>
              )}
            </div>
          </div>
        ))}

        {model.isGenerating && (
          <div className="chat-message chat-message--assistant">
            <div className="chat-message-avatar">◆</div>
            <div className="chat-message-content">
              <div className="chat-typing">
                <span className="dot" />
                <span className="dot" />
                <span className="dot" />
              </div>
            </div>
          </div>
        )}

        <div ref={messagesEndRef} />
      </div>

      <div className="chat-input-area">
        <div className="chat-input-wrapper">
          <textarea
            ref={inputRef}
            className="chat-input"
            value={model.chatInput}
            onChange={(e) => dispatch({ type: 'CHAT_INPUT', value: e.target.value })}
            onKeyDown={handleKeyDown}
            placeholder="Describe your app..."
            rows={1}
            disabled={model.isGenerating}
          />
          <button
            className="chat-send"
            onClick={onSubmit}
            disabled={!model.chatInput.trim() || model.isGenerating}
          >
            {model.isGenerating ? '…' : '↑'}
          </button>
        </div>
        <div className="chat-input-hints">
          <span>↵ to send</span>
          <span>shift+↵ for newline</span>
        </div>
      </div>
    </div>
  );
}
