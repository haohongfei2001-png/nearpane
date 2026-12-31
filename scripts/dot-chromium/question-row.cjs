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
      & .messages-scroll {
        inset-block: calc(var(--np-top) + var(--np-tools)) 0 !important;
        clip-path: none !important; scroll-padding-block: 0 !important;
        scroll-behavior: auto !important;
        & > .message-list, & > .message-list:only-child {
          padding: 2px 10px 0 !important;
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
        &[data-np-busy] .justify-self-end:has(> button:is([data-testid*="stop" i],[aria-label*="停止"],[aria-label^="stop" i],[title^="stop" i],[title*="停止"])) {
          gap: 2px !important;
          & > button {
            appearance: none !important; border: 0 !important; color: inherit !important;
            background-color: transparent !important;
            &:enabled { cursor: pointer }
            &:last-child { background-color: color-mix(in srgb, currentColor 9%, transparent) !important }
            &:enabled:hover { background-color: color-mix(in srgb, currentColor 16%, transparent) !important }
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
// Run in the isolated document. Do not read clipboardData or retain a copy.
// The host's focus check cannot distinguish two editors in the same frame.
exports.pasteGuard = function pasteGuard(listen, scope, valid) {
  // One SPA editor can survive a switch of conversation. Ignore transient
  // message anchors and use the same identity as the compact question row.
  const routeKey = () => scope.location.pathname + '?' + (new URL(scope.location.href).searchParams.get('id') || '')
  const matches = target => target.route === routeKey() && valid(target.field)
  let request, delivery
  const invalidate = () => {
    request = undefined
    if (delivery) delivery.invalid = true
  }
  for (const type of ['blur', 'focusout', 'compositionstart', 'beforeinput', 'input']) {
    listen(scope, type, invalidate, true)
  }
  listen(scope, 'paste', event => {
    if (!delivery || !event.isTrusted) return
    const current = delivery
    delivery = undefined
    if (current.invalid ||
        !current.field.contains(event.target) || !matches(current)) {
      event.preventDefault()
      event.stopImmediatePropagation()
    }
  }, true)
  return {
    routeKey,
    request(field) { request = { field, route:routeKey() } },
    invalidate,
    cancel() { request = delivery = undefined },
    consume(command = 'paste') {
      const target = request
      request = undefined
      if (!target || !matches(target)) return false
      if (command === 'paste') delivery = target
      return true
    }
  }
}

// Called only for a native editable context menu in the isolated world.
// Keep the field identity here. Never return its value or selection to the host.
exports.bindMenu = function bindMenu(id, x, y, guardPaste) {
  globalThis.dotMenu?.cancel()
  const field = document.activeElement
  if (!field?.matches('input,textarea') && !field?.isContentEditable) return false
  if (!field.contains(document.elementFromPoint(x, y))) return false
  const life = new AbortController()
  const listen = (el, type, fn, capture) => el.addEventListener(type, fn, { capture, signal:life.signal })
  const guard = guardPaste(listen, window, target =>
    document.hasFocus() && document.activeElement === target && target.isConnected)
  guard.request(field)
  globalThis.dotMenu = { id, consume:guard.consume, cancel() { life.abort(); delete globalThis.dotMenu } }
  return true
}

exports.mount = function mountQuestionRow(enabled, guardPaste) {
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
    button:last-child::after {
      content:""; width:3px; height:3px; border-radius:50%; background:currentColor;
      box-shadow:-5px 0 currentColor, 5px 0 currentColor
    }
    /* Reserve the full width of the original button plus its insets.
       Both positions are relative to the pane, not the viewport. */
    button:first-child { margin-right:calc(var(--np-key) + 10px) }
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
  const paste = action('粘贴', requestPaste)
  const more = action('', () => {
    tools = !tools
    render()
  })
  more.setAttribute('aria-label','更多操作')
  let pane, field, footer, log, list, spacer, route
  let tools = false, composing = false, frame, pasteReady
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
    const mode = blank && !tools && !activeTask && field.isContentEditable ? 'empty' : 'write'
    if (mode !== 'empty') field.removeAttribute('data-np-hint')
    else if (!field.hasAttribute('data-np-hint') && !field.matches('[data-placeholder]') &&
        !field.querySelector('[data-placeholder]') && ![field,field.firstElementChild].some(el =>
          el && !['none','normal','""'].includes(getComputedStyle(el,'::before').content))) {
      set(field, 'npHint', '问一句…')
    }
    set(pane, 'npDot', mode)
    pane.toggleAttribute('data-np-tools', tools)
    pane.toggleAttribute('data-np-busy', activeTask)
    paste.hidden = mode !== 'empty' || !pasteReady
    more.setAttribute('aria-expanded', String(tools))
    more.title = tools ? '收起操作' : '更多操作'
  }
  // The host receives a single trusted gesture bit, never the pasteboard.
  // Recheck focus in both processes before invoking the native paste command.
  globalThis.waitForDotPaste = () => new Promise(resolve => {
    pasteReady = resolve
    if (pane) render()
  })
  const inEditor = selection => !!selection && field.contains(selection.anchorNode) &&
    field.contains(selection.focusNode)
  function requestPaste(event) {
    if (!event.isTrusted || !pasteReady || !pane || paste.hidden || !document.hasFocus() ||
        !field.isContentEditable || !empty() || composing || busy()) return
    if (event.detail > 1 || route !== routeKey()) return
    const box = paste.getBoundingClientRect()
    if (box.width < 28 || box.height < 26 || document.elementFromPoint(box.x+box.width/2, box.y+box.height/2) !== host) return
    const target = field
    field.focus({preventScroll:true})
    if (field !== target || route !== routeKey() || document.activeElement !== target || !empty()) return
    // DOM focus and the actual insertion point can disagree on first use.
    // Only set a caret here, as part of the click on the empty editor.
    const selection = window.getSelection()
    if (!inEditor(selection)) selection?.collapse(field.querySelector('p') || field, 0)
    if (!inEditor(selection)) return
    pasteGuard.request(field)
    pasteReady(true)
    pasteReady = undefined
    paste.hidden = true
  }
  const pasteGuard = guardPaste(listen, window, target =>
    target === field && field.isConnected && field.isContentEditable && document.hasFocus() &&
    document.activeElement === field && empty() && !composing && !busy() &&
    inEditor(window.getSelection()))
  const { routeKey } = pasteGuard
  globalThis.consumeDotPaste = pasteGuard.consume
  globalThis.cancelDotPaste = pasteGuard.cancel
  function release() {
    tools = composing = false
    pasteGuard.invalidate()
    route = undefined
    resize.disconnect()
    host.remove()
    field?.removeAttribute('data-np-hint')
    spacer?.removeAttribute('data-np-spacer')
    pane?.removeAttribute('data-np-tools')
    pane?.removeAttribute('data-np-busy')
    pane?.removeAttribute('data-np-dot')
    pane = field = log = list = spacer = footer = undefined
  }
  function update() {
    frame = undefined
    const selector = 'main.thread-pane > .conversation-footer .composer-wrap .ProseMirror'
    // Providers briefly disable editing between submission and the first
    // token. Preserve the native editor until the provider replaces it.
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
        pasteGuard.invalidate()
        composing = false
      }
      field = next
      footer = nextFooter
      pane = footer.parentElement
    }
    if (host.parentElement !== pane) pane.append(host)
    if (routeKey() !== route) {
      tools = false
      pasteGuard.invalidate()
      route = routeKey()
    }
    const thread = pane.querySelector('.messages-scroll')
    const items = thread?.querySelector(':scope > .message-list')
    if (list !== items || log !== thread) {
      resize.disconnect()
      log = thread
      list = items
      if (list) { resize.observe(log); resize.observe(footer) }
    }
    const sibling = list?.nextElementSibling
    if (spacer && spacer !== sibling) { spacer.removeAttribute('data-np-spacer'); spacer = undefined }
    if (sibling?.matches('div:empty:last-child:not([role])') && !spacer &&
        Math.abs(sibling.offsetHeight - footer.offsetHeight) <= 1) {
      spacer = sibling
      spacer.dataset.npSpacer = ''
    }
    render()
  }
  function queue() { if (!frame) frame = requestAnimationFrame(update) }
  const resize = new ResizeObserver(queue)
  const observer = new MutationObserver(changes => {
    if (!pane && !changes.some(change => change.type !== 'characterData' &&
        (change.target.closest?.('.conversation-footer') ||
          Array.from(change.addedNodes).some(n => n.nodeType === 1 &&
            (n.matches('.conversation-footer') || n.querySelector('.conversation-footer')))))) return
    // Streaming changes inside the transcript never drive the composer.
    if (!pane || !field.isConnected || !host.isConnected ||
        changes.some(change => footer.contains(change.target) ||
          (change.type === 'childList' && (!log || !list?.isConnected ||
            change.target === log || !log.contains(change.target))))) queue()
  })
  observer.observe(document.documentElement, {subtree:true, childList:true, characterData:true, attributes:true,
    attributeFilter:['contenteditable','aria-busy','aria-pressed','aria-label','title','data-recording','data-testid','data-attachment',
      'role']})
  listen(document, 'compositionstart', e => {
    if (field?.contains(e.target)) {
      composing = true
      pasteGuard.invalidate()
      render()
    }
  }, true)
  listen(document, 'compositionend', e => { if (field?.contains(e.target)) { composing = false; queue() } }, true)
  listen(document, 'input', e => {
    if (field?.contains(e.target)) {
      pasteGuard.invalidate()
      queue()
    }
  }, true)
  listen(document, 'keydown', e => {
    if (!pane || e.isComposing || composing) return
    if (e.key === 'Escape' && !document.querySelector('[role=dialog],dialog[open],[role=menu]')) {
      tools = false
      render()
    }
  })
  listen(document, 'pointerdown', e => {
    if (!pane || e.target === host || footer.contains(e.target) || e.target.closest('.shell-header-controls,.origin-top')) return
    if (tools) {
      tools = false
      render()
    }
  }, true)
  listen(document, 'click', e => {
    if (pane && !list?.childElementCount && pane.contains(e.target) &&
        !footer.contains(e.target) && !e.target.closest('a,button,[role=button],input,video,[contenteditable]') &&
        e.target !== host && !window.getSelection()?.toString()) field.focus({preventScroll:true})
  })
  listen(size, 'change', queue)
  listen(window.navigation, 'currententrychange', queue)
  listen(window, 'popstate', queue)
  globalThis.stopQuestionRow = () => {
    life.abort()
    observer.disconnect()
    cancelAnimationFrame(frame)
    release()
    pasteReady?.(false)
    delete globalThis.cancelDotPaste
    delete globalThis.consumeDotPaste
    delete globalThis.waitForDotPaste
    delete globalThis.stopQuestionRow
  }
  update()
}
