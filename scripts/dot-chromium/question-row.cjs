'use strict'

// The unmodified compact sheet is the fallback. Only opt in after finding
// the actual editor, both action groups and a way back to the full tools.
exports.styles = `
  body:has(main.thread-pane[data-np-dot] > .conversation-footer .composer-wrap) {
    --np-row: 34px;
    --np-tools: 0px;
    &:has(main[data-np-tools]) { --np-tools: var(--np-bar) }
    &:not(:has(main[data-np-tools])) :is(.shell-header-controls,.origin-top:has(.reply-chain-room-avatar)) {
      display: none !important
    }
    & .shell-header-controls { inset-block-start: 0 !important; inset-inline-end: 32px !important }
    & :is(.shell-header-controls,.origin-top:has(.reply-chain-room-avatar)) button,
    & main[data-np-tools] > .conversation-footer :is(.justify-self-end,.justify-self-start,.h-0) button {
      appearance: none !important; border: 0 !important; background-color: transparent !important;
      border-radius: 50% !important; color: inherit !important; cursor: pointer;
      &:hover { background-color: color-mix(in srgb, currentColor 8%, transparent) !important }
    }
    & main[data-np-dot] {
      --np-top: max(var(--np-row), var(--np-footer, var(--np-row)));
      &[data-np-dot="read"] { --np-top: var(--np-row) }
      & .messages-scroll {
        inset-block: calc(var(--np-top) + var(--np-tools)) 0 !important;
        clip-path: none !important; scroll-padding-block: 0 !important;
        scroll-behavior: auto !important;
        & > .message-list, & > .message-list:only-child {
          padding: 2px 10px var(--np-tail, 0px) !important;
          box-sizing: border-box !important
        }
        & > .message-list + [data-np-spacer]:empty { block-size: 0 !important }
      }
      & > .conversation-footer {
        position: absolute !important; inset: var(--np-tools) 0 auto !important;
        box-sizing: border-box !important; padding: 0 32px 0 2px !important;
        min-block-size: var(--np-row) !important;
        background: transparent !important; transform: none !important;
        & .reply-chain-host { max-block-size: max(34px, 100dvh - var(--np-tools) - 30px) !important }
        & .composer-wrap { padding-block: 1px !important }
        & .ProseMirror:focus-visible { outline: none !important }
        & .composer-wrap div:has(> .justify-self-start):has(> .justify-self-end):has(.ProseMirror:focus-visible) {
          outline: 1px solid color-mix(in srgb, currentColor 20%, transparent) !important;
          outline-offset: -1px !important; border-radius: 16px !important
        }
        @media (forced-colors:active) {
          & .ProseMirror:focus-visible { outline: 2px solid Highlight !important; outline-offset: -2px !important }
        }
        & .ProseMirror[data-np-hint]::before {
          content: attr(data-np-hint); color: color-mix(in srgb,currentColor 66%,transparent);
          position: absolute; pointer-events: none; line-height:22px; font-size:14px
        }
        & .justify-self-end button { border-radius: 50% !important }
        & .justify-self-end button:hover { background-color: color-mix(in srgb, currentColor 8%, transparent) !important }
        & .justify-self-end button:is([aria-label="发送"],[data-testid="send-button"],[type=submit]):enabled {
          appearance: none !important; cursor: pointer; font-size: 17px !important;
          color: Canvas !important; background-color: CanvasText !important; border: 0 !important
        }
        & .composer-wrap .mx-auto:has(.ProseMirror) { padding-inline: 1px !important }
        & .composer-wrap div:has(> .justify-self-start):has(> .justify-self-end):has(.ProseMirror) {
          min-block-size: 32px !important;
          & > div:has(.ProseMirror) {
            padding-inline: 2px !important;
            max-block-size: clamp(22px, round(down, 100dvh - 54px, 22px), 66px) !important
          }
        }
      }
      &:not([data-np-tools]) {
        & > .conversation-footer > .h-0 > button,
        & .composer-wrap .justify-self-start,
        &:not([data-np-busy]) .composer-wrap .justify-self-end button:is([aria-label="语音输入"],[data-testid="voice-mode-button"],[aria-label="Voice input" i]):not([aria-pressed=true]):not(:only-child) {
          display: none !important
        }
        & .composer-wrap div:has(> .justify-self-start):has(> .justify-self-end):has(.ProseMirror) {
          grid-template-columns: 0 minmax(0, 1fr) auto !important;
          background: transparent !important; box-shadow: none !important; border-color: transparent !important
        }
        &[data-np-dot="empty"] > .conversation-footer { padding-inline-end: 110px !important }
        &[data-np-dot="empty"] .composer-wrap .justify-self-end { display: none !important }
        &[data-np-dot="read"] > .conversation-footer { display: none !important }
        /* While streaming keep the provider's actual Stop button next to
           the question, without reopening a blank composer underneath. */
        &[data-np-dot="stop"] .composer-wrap div:has(> .justify-self-end) > div:has(.ProseMirror) {
          display: none !important
        }
        &[data-np-dot="stop"] .justify-self-end {
          gap: 2px !important;
          & button {
            appearance: none !important; border: 0 !important; color: inherit !important;
            background-color: transparent !important; cursor: pointer;
            &:last-child { background-color: color-mix(in srgb, currentColor 9%, transparent) !important }
            &:hover { background-color: color-mix(in srgb, currentColor 16%, transparent) !important }
          }
        }
      }
      &[data-np-tools] > .conversation-footer > .h-0 > button {
        position: fixed !important; inset: 1px 4px auto auto !important
      }
      & > [data-np-actions] {
        position: absolute !important; inset: var(--np-tools) 0 auto !important;
        display: block !important; block-size: 34px !important;
        z-index: 5 !important; pointer-events: none !important;
        color: inherit !important; background: transparent !important
      }
    }
  }
`

// Serialized into an isolated world in the top-level conversation document.
// No messages or drafts leave the page. Do not clone or synthesize an editor,
// click any provider action, retain a transcript, or intercept typing.
exports.mount = function mountQuestionRow(enabled) {
  globalThis.stopQuestionRow?.()
  if (!enabled) return
  const life = new AbortController()
  const listen = (el, type, fn, capture = false) =>
    el?.addEventListener(type, fn, { capture, signal: life.signal })
  const host = document.createElement('div')
  host.dataset.npActions = ''
  const shadow = host.attachShadow({mode:'closed'})
  const sheet = new CSSStyleSheet()
  sheet.replaceSync(`
    :host { font: 14px/20px -apple-system, system-ui, sans-serif }
    div { display:flex; align-items:center; justify-content:flex-end; height:34px; padding:0 3px 0 7px }
    button {
      all:unset; display:flex; box-sizing:border-box; flex:none; cursor:pointer;
      pointer-events:auto; height:28px; min-width:28px; justify-content:center; align-items:center;
      font:500 13px/18px -apple-system,system-ui,sans-serif; padding:0 5px;
      color:inherit; border-radius:10px
    }
    [hidden] { display:none }
    button:hover { background:color-mix(in srgb, currentColor 6%, transparent) }
    button:active { background:color-mix(in srgb, currentColor 12%, transparent) }
    button:focus-visible { outline: 2px solid currentColor; outline-offset:-2px }
    button:first-child { min-width:0; flex:1; justify-content:flex-start; padding:0 3px }
    div[data-stop] button:first-child { margin-right:calc(var(--np-key) + 6px) }
    div[data-pair] button:first-child { margin-right:calc(2 * var(--np-key) + 8px) }
    button:disabled { cursor:default }
    button:disabled:hover { background:transparent }
    span { white-space:nowrap; overflow:hidden; text-overflow:ellipsis; font-size:14px; font-weight:600 }
    button:last-child::after {
      content:""; width:3px; height:3px; border-radius:50%; background:currentColor;
      box-shadow:-5px 0 currentColor, 5px 0 currentColor
    }
    /* Reserve the full width of the original button plus its insets.
       Both positions are relative to the pane, not the viewport. */
    button:nth-child(3) { margin-right:calc(var(--np-key) + 10px) }
    button[aria-expanded=true]::after {
      content:"×"; font-size:19px; width:auto; height:auto; background:none; box-shadow:none
    }
    @media (forced-colors:active) { button:last-child::after { content:"…"; width:auto; height:auto; box-shadow:none } }
  `)
  shadow.adoptedStyleSheets = [sheet]
  const bar = document.createElement('div')
  shadow.append(bar)
  function action(label, click) {
    const button = document.createElement('button')
    button.type = 'button'
    button.textContent = label
    button.addEventListener('click', click)
    bar.append(button)
    return button
  }
  const title = action('', edit)
  const subject = document.createElement('span')
  title.append(subject)
  const again = action('再问', edit)
  const paste = action('粘贴', requestPaste)
  const more = action('', () => {
    tools = !tools
    render()
  })
  more.setAttribute('aria-label','更多操作')
  let pane, field, footer, log, list, spacer, route, prompt, pending, timer
  let writing = false, tools = false, composing = false, frame, pasteReady, pasteRequest
  let anchor, pinned = false, lastEdit
  const normalize = text => text.replace(/\s+/g, ' ').trim()
  const heading = text => text.length > 160 ? text.slice(0,159) + '…' : text
  const roles = '[data-message-author-role],[data-author-role],.message-body'
  const notUser = '[data-message-author-role]:not([data-message-author-role=user]),[data-author-role]:not([data-author-role=user]),[role=alert]'
  const statuses = names => names.map(name =>
    `[data-message-status="${name}" i],[data-status="${name}" i]`).join(',')
  const failed = statuses(['failed','error','cancelled','canceled','rejected','retry']) + ',[role=alert]'
  const sending = statuses(['pending','sending','queued'])
  const marked = (row, selector) => row.closest(selector) || row.querySelector(selector)
  const routeKey = () => location.pathname + '?' + (new URL(location.href).searchParams.get('id') || '')
  const size = matchMedia('(min-width: 176px) and (min-height: 96px)')
  const empty = () => !field.textContent.trim() && !field.querySelector('img,video,[contenteditable=false]')
  const stopSelector = 'button:is([data-testid*="stop" i],[aria-label*="停止"],[aria-label^="stop" i],[title^="stop" i],[title*="停止"])'
  const busy = () => footer.querySelector([
    '[data-testid*="stop" i]', stopSelector, '[aria-busy="true"]', '[data-recording="true"]', '[role="alert"]',
    '[role="progressbar"]', '[data-attachment]',
    'button[aria-label*="取消"]', 'button[aria-label^="cancel" i]', '.justify-self-end [aria-pressed=true]',
    '.composer-wrap > :not(.mx-auto):not(:has(.ProseMirror)):not(:empty)'
  ].join(',')) ||
    Array.from(footer.querySelectorAll('input[type=file]')).some(item => item.files?.length)
  const set = (el, key, value) => { if (el.dataset[key] !== value) el.dataset[key] = value }
  function render() {
    if (!pane) return
    const activeTask = !!busy()
    const blank = !composing && empty()
    // During handoff the provider may keep a second control beside Stop.
    // Keep both native hit targets and reserve their space in the heading.
    const stop = activeTask && footer.querySelector('.justify-self-end > ' + stopSelector +
      ':last-child:is(:first-child,button:first-child + button)')
    const reading = prompt && blank && !writing && !tools && (!activeTask || stop)
    const mode = reading ? (stop ? 'stop' : 'read') :
      blank && !tools && !activeTask && field.isContentEditable ? 'empty' : 'write'
    if (mode !== 'empty') field.removeAttribute('data-np-hint')
    else if (!field.hasAttribute('data-np-hint') && !field.matches('[data-placeholder]') &&
        !field.querySelector('[data-placeholder]') && ![field,field.firstElementChild].some(el =>
          el && !['none','normal','""'].includes(getComputedStyle(el,'::before').content))) {
      set(field, 'npHint', prompt ? '接着问…' : '问一句…')
    }
    set(pane, 'npDot', mode)
    pane.toggleAttribute('data-np-tools', tools)
    pane.toggleAttribute('data-np-busy', activeTask)
    title.hidden = !reading
    title.disabled = !field.isContentEditable
    again.hidden = mode !== 'read' || !field.isContentEditable
    bar.toggleAttribute('data-stop', mode === 'stop')
    bar.toggleAttribute('data-pair', mode === 'stop' && !!stop.previousElementSibling)
    paste.hidden = mode !== 'empty' || !pasteReady
    more.setAttribute('aria-expanded', String(tools))
    more.title = tools ? '收起操作' : '更多操作'
    const label = heading(prompt || '')
    if (subject.textContent !== label) {
      subject.textContent = title.title = label
      title.setAttribute('aria-label', label + '，再问')
    }
  }
  function edit(event) {
    if (!field.isContentEditable) return
    lastEdit = event?.detail ? {x:event.clientX,y:event.clientY,at:event.timeStamp} : undefined
    writing = true
    tools = false
    render()
    field.focus({preventScroll:true})
  }
  // The host receives a single trusted gesture bit, never the pasteboard.
  // Recheck focus in both processes before invoking the native paste command.
  globalThis.waitForDotPaste = () => new Promise(resolve => {
    pasteRequest = undefined
    pasteReady = resolve
    if (pane) render()
  })
  const inEditor = selection => !!selection && field.contains(selection.anchorNode) &&
    field.contains(selection.focusNode)
  function requestPaste(event) {
    if (!event.isTrusted || !pasteReady || !pane || paste.hidden || !document.hasFocus() ||
        !field.isContentEditable || !empty() || composing || busy()) return
    // A second click on the question must not paste data into a newly
    // revealed editor, even on platforms that restart the click count.
    if (event.detail > 1 || (event.detail && lastEdit && event.timeStamp - lastEdit.at < 500 &&
        Math.hypot(event.clientX - lastEdit.x, event.clientY - lastEdit.y) < 5)) return
    const box = paste.getBoundingClientRect()
    if (box.width < 28 || box.height < 26 || document.elementFromPoint(box.x+box.width/2, box.y+box.height/2) !== host) return
    const target = field
    edit()
    if (field !== target || document.activeElement !== target || !empty()) return
    // DOM focus and the actual insertion point can disagree on first use.
    // Only set a caret here, as part of the click on the empty editor.
    const selection = window.getSelection()
    if (!inEditor(selection)) selection?.collapse(field.querySelector('p') || field, 0)
    if (!inEditor(selection)) return
    pasteRequest = field
    pasteReady(true)
    pasteReady = undefined
    paste.hidden = true
  }
  globalThis.consumeDotPaste = () => {
    const target = pasteRequest
    pasteRequest = undefined
    return !!target && target === field && field.isConnected && field.isContentEditable && document.hasFocus() &&
      document.activeElement === field && routeKey() === route && empty() && !composing && !busy() &&
      inEditor(window.getSelection())
  }
  function clearIntent() {
    clearTimeout(timer)
    pending = undefined
  }
  function intent(event) {
    if (!field || !event.isTrusted || composing || event.isComposing || event.keyCode === 229) return
    if (event.type === 'keydown') {
      if (event.key !== 'Enter' || event.shiftKey || event.altKey || !field.contains(event.target)) return
    } else if (!event.target.closest('.justify-self-end button,button[type=submit]') ||
               !footer.contains(event.target)) return
    const text = normalize(field.textContent)
    if (!text) return
    clearIntent()
    // Only a newly appended outgoing message matching this explicit gesture
    // can turn into a heading. An empty editor alone is not a send.
    unpin()
    // Loading history can insert the same word at the other end of the
    // conversation. Bound this attempt to the current list and its tail.
    let after = list?.lastElementChild
    while (after?.matches(':empty')) after = after.previousElementSibling
    pending = { text, list, after, added: new Set() }
    timer = setTimeout(clearIntent, 12000)
  }
  function confirm() {
    if (!pending || !list || !empty()) return
    const { after } = pending
    if (list !== pending.list || (after && !list.contains(after))) return clearIntent()
    // Some builds keep an empty spacer as the final child, or mount text
    // into an initially empty wrapper. Compare only newly inserted content.
    for (const part of pending.added) {
      if (!part.isConnected || !list.contains(part) || part === list) continue
      // A single React commit can append a whole turn. Pin only the user
      // message, never a wrapper that includes the answer as well.
      const bodies = part.querySelectorAll('.message-bubble,.markdown-prose-text')
      const candidates = bodies.length ? bodies : part.querySelectorAll(roles)
      for (const body of candidates.length ? candidates : [part]) {
        if (after && (after.contains(body) ||
            !(after.compareDocumentPosition(body) & Node.DOCUMENT_POSITION_FOLLOWING))) continue
        if (body.closest(notUser)) continue
        if (normalize(body.textContent) !== pending.text) continue
        const row = body.closest(roles) || body
        if (marked(row, failed)) return clearIntent()
        if (marked(row, sending)) continue
        prompt = pending.text
        clearIntent()
        anchor = normalize(row.textContent) === normalize(body.textContent) ? row : body
        pinned = true
        writing = tools = false
        return
      }
    }
  }
  function unpin() { pinned = false }
  // A provider can replace an optimistic row, or reject it after first
  // painting it. Only follow a stable identity within this conversation.
  function reconcileTurn() {
    if (!anchor) return
    if (!list?.contains(anchor)) {
      const id = anchor.closest('[data-message-id]')?.dataset.messageId
      anchor = id && list?.querySelector(`[data-message-id="${CSS.escape(id)}"]`)
    }
    // The provider can reuse an existing node for a different question.
    // Compare the complete text, including the part beyond the displayed title.
    if (!anchor || normalize(anchor.textContent) !== prompt ||
        anchor.closest(notUser) || marked(anchor.closest(roles) || anchor, failed)) {
      prompt = anchor = undefined
      unpin()
      pane.style.removeProperty('--np-tail')
    }
  }
  function resetTurn() {
    clearIntent()
    prompt = anchor = pasteRequest = lastEdit = undefined
    writing = tools = composing = pinned = false
    pane?.style.removeProperty('--np-tail')
  }
  // Keep the first line at the top, including when a short response has
  // insufficient scroll range. Never delete earlier turns or a long answer.
  function positionReply() {
    if (!anchor || !log) return
    const start = anchor.getBoundingClientRect().bottom
    const previous = parseFloat(pane.style.getPropertyValue('--np-tail')) || 0
    const end = list.getBoundingClientRect().bottom - previous
    const space = Math.max(0, Math.round(log.clientHeight - (end - start)))
    if (space !== previous) pane.style.setProperty('--np-tail', space + 'px')
    if (pinned) {
      const dy = start - log.getBoundingClientRect().top
      if (Math.abs(dy) > 0.75) log.scrollTop += dy
    }
  }
  function release() {
    clearIntent()
    resize.disconnect()
    host.remove()
    field?.removeAttribute('data-np-hint')
    spacer?.removeAttribute('data-np-spacer')
    pane?.removeAttribute('data-np-tools')
    pane?.removeAttribute('data-np-busy')
    pane?.removeAttribute('data-np-dot')
    resetTurn()
    pane = field = log = list = spacer = footer = undefined
  }
  function update() {
    frame = undefined
    const selector = 'main.thread-pane > .conversation-footer .composer-wrap .ProseMirror'
    // Providers briefly disable editing between submission and the first
    // token. Keep the existing turn while the same editor remains mounted.
    const next = size.matches && (document.querySelector(selector + '[contenteditable=true]') ||
      (field?.isConnected && field.matches(selector) && field))
    const grid = next && next.closest('div:has(> .justify-self-start):has(> .justify-self-end)')
    if (!grid || (next !== field && !grid.querySelector('.justify-self-end button'))) {
      if (pane) release()
      return
    }
    const nextFooter = next.closest('.conversation-footer')
    if (field !== next || footer !== nextFooter || nextFooter.parentElement !== pane) {
      if (nextFooter.parentElement !== pane) release()
      else {
        field?.removeAttribute('data-np-hint')
        pasteRequest = lastEdit = undefined
        composing = false
      }
      field = next
      footer = nextFooter
      pane = footer.parentElement
    }
    if (host.parentElement !== pane) pane.append(host)
    if (routeKey() !== route) { resetTurn(); route = routeKey() }
    const thread = pane.querySelector('.messages-scroll')
    const items = thread?.querySelector(':scope > .message-list')
    if (list !== items || log !== thread) {
      resize.disconnect()
      log = thread
      list = items
      if (list) { resize.observe(log); resize.observe(list) }
    }
    const sibling = list?.nextElementSibling
    if (spacer && spacer !== sibling) { spacer.removeAttribute('data-np-spacer'); spacer = undefined }
    if (sibling?.matches('div:empty:last-child:not([role])') && !spacer &&
        Math.abs(sibling.offsetHeight - footer.offsetHeight) <= 1) {
      spacer = sibling
      spacer.dataset.npSpacer = ''
    }
    reconcileTurn()
    confirm()
    render()
    positionReply()
  }
  function queue() { if (!frame) frame = requestAnimationFrame(update) }
  const resize = new ResizeObserver(queue)
  const observer = new MutationObserver(changes => {
    if (!pane && !changes.some(change => change.type !== 'characterData' &&
        (change.target.closest?.('.conversation-footer') ||
          Array.from(change.addedNodes).some(n => n.nodeType === 1 &&
            (n.matches('.conversation-footer') || n.querySelector('.conversation-footer')))))) return
    if (pending) {
      for (const change of changes) {
        for (const child of change.addedNodes) {
          const element = child.nodeType === 1 ? child : child.parentElement
          if (element?.closest('.message-list')) pending.added.add(element)
        }
      }
    }
    if (!pane || !field.isConnected || !host.isConnected || pending || (anchor && !anchor.isConnected) ||
        changes.some(change => footer.contains(change.target) ||
          (anchor && (change.target.contains(anchor) || (anchor.closest(roles) || anchor).contains(change.target))) ||
          (change.type === 'childList' && (!log || !list?.isConnected ||
            change.target === log || !log.contains(change.target))))) queue()
  })
  observer.observe(document.documentElement, {subtree:true, childList:true, characterData:true, attributes:true,
    attributeFilter:['contenteditable','aria-busy','aria-pressed','aria-label','title','data-recording','data-testid','data-attachment',
      'data-status','data-message-status','data-message-author-role','data-author-role','role']})
  listen(document, 'click', intent, true)
  listen(document, 'keydown', intent, true)
  listen(document, 'compositionstart', e => { if (field?.contains(e.target)) composing = true }, true)
  listen(document, 'compositionend', e => { if (field?.contains(e.target)) { composing = false; queue() } }, true)
  listen(document, 'input', e => {
    if (field?.contains(e.target)) {
      if (!empty()) { unpin(); clearIntent() }
      writing = true
      queue()
    }
  }, true)
  listen(document, 'keydown', e => {
    if (!pane || e.isComposing || composing) return
    if (e.key === 'Escape' && !document.querySelector('[role=dialog],dialog[open],[role=menu]')) {
      tools = false
      if (empty()) writing = false
      render()
    } else if (['PageUp','PageDown','Home','End','ArrowUp','ArrowDown'].includes(e.key)) unpin()
  })
  listen(document, 'pointerdown', e => {
    if (!pane || e.target === host || footer.contains(e.target) || e.target.closest('.shell-header-controls,.origin-top')) return
    if (log?.contains(e.target)) unpin()
    if (tools || (prompt && writing && empty())) {
      tools = false
      if (empty()) writing = false
      render()
    }
  }, true)
  listen(document, 'click', e => {
    if (pane && !prompt && !list?.childElementCount && pane.contains(e.target) &&
        !footer.contains(e.target) && !e.target.closest('a,button,[role=button],input,video,[contenteditable]') &&
        e.target !== host && !window.getSelection()?.toString()) edit()
  })
  listen(document, 'wheel', e => { if (log?.contains(e.target)) unpin() }, true)
  listen(document, 'scroll', e => { if (pinned && e.target === log) queue() }, true)
  listen(size, 'change', queue)
  listen(window.navigation, 'currententrychange', queue)
  listen(window, 'popstate', queue)
  globalThis.stopQuestionRow = () => {
    life.abort()
    observer.disconnect()
    cancelAnimationFrame(frame)
    release()
    pasteReady?.(false)
    delete globalThis.consumeDotPaste
    delete globalThis.waitForDotPaste
    delete globalThis.stopQuestionRow
  }
  update()
}
