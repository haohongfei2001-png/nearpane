// Called only in a newly-created, native-ID-bound ChatGPT tab. Setup may insert
// the synthetic marker into an EMPTY composer. The observer never replaces
// files setters, fetch, submit, event handlers, or the product's upload code.
function nearpaneFileClickObservation(config) {
  const key = '__nearpaneFileClick_' + config.nonce;
  const existing = globalThis[key];
  if (existing) return JSON.stringify(existing.snapshot());
  if (location.origin !== 'https://chatgpt.com' || !['', '/'].includes(location.pathname))
    return JSON.stringify({ready: false, reason: 'not-new-chat'});
  const editors = Array.from(document.querySelectorAll('#prompt-textarea, [role="textbox"][contenteditable="true"]'))
    .filter(node => node.getBoundingClientRect().width > 0 && node.getBoundingClientRect().height > 0);
  const editor = editors.length === 1 ? editors[0] : null;
  const visible = editor && editor.isConnected && editor.getBoundingClientRect().width > 0
    && editor.getBoundingClientRect().height > 0;
  if (!visible || !editor.isContentEditable)
    return JSON.stringify({ready: false, reason: 'composer-unavailable', documentReady: document.readyState});
  const text = () => editor.textContent || '';
  const messageCount = () => document.querySelectorAll('[data-message-author-role="user"]').length;
  const baseline = messageCount();
  if (text().replace(/\u200b/g, '').trim().length || baseline)
    return JSON.stringify({ready: false, reason: 'draft-or-messages-not-empty', draftLength: text().length, userMessages: baseline});
  const state = {events: [], files: [], errors: [], submit: 0, sendClick: 0,
    pendingHashes: 0, maxUserMessages: baseline, start: performance.now()};
  const knownFiles = new WeakMap();
  function observe(event) {
    const field = event.target;
    if (!(field instanceof HTMLInputElement) || field.type !== 'file') return;
    const files = Array.from(field.files || []);
    const item = {kind: event.type, trusted: event.isTrusted, count: files.length, elapsedMS: performance.now() - state.start};
    state.events.push(item);
    for (const file of files) {
      if (knownFiles.has(file)) continue;
      const fact = {name: file.name === config.fileName ? file.name : null,
        unexpectedName: file.name !== config.fileName, size: file.size, type: file.type, sha256: null};
      knownFiles.set(file, fact); state.files.push(fact);
      // A concurrent unrelated file is only flagged, never read or named.
      if (fact.unexpectedName) continue;
      state.pendingHashes++;
      file.arrayBuffer().then(bytes => crypto.subtle.digest('SHA-256', bytes)).then(hash => {
        fact.sha256 = Array.from(new Uint8Array(hash), v => v.toString(16).padStart(2, '0')).join('');
      }).catch(error => state.errors.push(String(error.name || 'hash-error')))
        .finally(() => state.pendingHashes--);
    }
  }
  document.addEventListener('input', observe, true);
  document.addEventListener('change', observe, true);
  document.addEventListener('submit', () => state.submit++, true);
  document.addEventListener('click', event => {
    const button = event.target instanceof Element && event.target.closest('button');
    if (button && (button.type === 'submit' || button.dataset.testid === 'send-button')) state.sendClick++;
  }, true);
  const mutations = new MutationObserver(() => {
    state.maxUserMessages = Math.max(state.maxUserMessages, messageCount());
  });
  mutations.observe(document.documentElement, {childList: true, subtree: true});
  const snapshot = () => ({ready: true, nonce: config.nonce, markerPreserved: text() === config.marker,
    editorStillConnected: editor.isConnected, draftLength: text().length, userMessagesBefore: baseline,
    userMessagesNow: messageCount(), maxUserMessages: state.maxUserMessages,
    submit: state.submit, sendClick: state.sendClick, inputEvents: state.events.filter(e => e.kind === 'input').length,
    changeEvents: state.events.filter(e => e.kind === 'change').length, events: state.events, files: state.files,
    pendingHashes: state.pendingHashes, errors: state.errors,
    attachmentNameVisible: editor.closest('form')?.innerText.includes(config.fileName) === true,
    elapsedMS: performance.now() - state.start, urlStillNew: ['', '/'].includes(location.pathname)});
  Object.defineProperty(globalThis, key, {value: {snapshot}, configurable: true});
  editor.focus();
  const inserted = document.execCommand('insertText', false, config.marker);
  if (!inserted || text() !== config.marker)
    return JSON.stringify({ready: false, reason: 'synthetic-marker-not-confirmed', draftLength: text().length});
  return JSON.stringify(snapshot());
}
