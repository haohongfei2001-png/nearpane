// Inlined into the offline-only Electron fixture. Real native clicks, synthetic
// provider events and a synthetic paste target. Never read the system clipboard.
{
  const inspect = body => wc.executeJavaScript(`(() => {
    const shell = document.querySelector('#embedded-test')
    const pane = shell.querySelector('.thread-pane')
    const field = pane.querySelector('.ProseMirror')
    const log = pane.querySelector('.messages-scroll')
    const list = log?.querySelector('.message-list')
    const footer = pane.querySelector('.conversation-footer')
    const send = pane.querySelector('.justify-self-end button:last-child')
    const hit = el => {
      const b = el.getBoundingClientRect()
      return b.width > 0 && b.height > 0 && b.top >= 0 && b.left >= 0 &&
        b.bottom <= innerHeight && b.right <= innerWidth &&
        el.contains(document.elementFromPoint(b.x + b.width/2, b.y + b.height/2))
    }
    ${body}
  })()`)
  const clickAt = (x, y, clickCount = 1) => {
    for (const type of ['mouseDown','mouseUp'])
      wc.sendInputEvent({type, x, y, button:'left', clickCount})
  }
  // Classic scrollbars narrow the pane without changing window.innerWidth.
  // Probe the real clickable span, keeping the shadow root closed in QA too.
  const pasteBounds = () => inspect(`
    const actions = pane.querySelector('[data-np-actions]')
    const box = actions.getBoundingClientRect()
    const y = Math.floor(box.top + box.height/2)
    const points = []
    for (let x=Math.ceil(box.left); x<box.right-32; ++x) {
      if (document.elementFromPoint(x,y) === actions) points.push(x)
    }
    return [points[0],points.at(-1),y]
  `)
  const clickAction = async offset => {
    const center = await inspect(`
      const b = pane.querySelector('[data-np-actions]').getBoundingClientRect()
      return [Math.round(b.right-${offset}),Math.round(b.top+b.height/2)]
    `)
    clickAt(...center)
  }
  const ready = async (expect, label) => {
    try { await check(() => inspect('return ' + expect), 'question row: ' + label) }
    catch (error) {
      const geometry = await inspect(`
        return [pane.dataset.npDot, ...[pane,footer,log,send,field,document.querySelector('#entry')].map(el=>{
          const r = el.getBoundingClientRect()
          return [r.x,r.y,r.width,r.height,hit(el)]
        })]
      `)
      throw Error(error.message + ' ' + JSON.stringify(geometry))
    }
  }
  const paste = wc.paste
  let pastes = 0
  wc.paste = () => { pastes++; void wc.insertText('trade-off') }
  try {
    await showBoard({x:pos.x+24,y:pos.y+24,width:236,height:134}, 'default question')
    await ready("innerWidth===236 && innerHeight===134 && pane.dataset.npDot === 'write' && hit(field) && hit(send)", 'first draft and send')
    await inspect(`
      window.originalShell = shell.cloneNode(true)
      field.firstElementChild.textContent = ''
      list.replaceChildren()
      shell.style.fontFamily = '-apple-system, sans-serif'
      shell.style.color = '#202422'
      shell.style.fontSize = '14px'
      send.setAttribute('aria-label','发送')
      send.parentElement.firstElementChild.setAttribute('aria-label','语音输入')
      send.addEventListener('click', () => {
        const item = document.createElement('div')
        item.className = 'message-body'
        item.textContent = field.textContent
        list.append(item)
        field.firstElementChild.textContent = ''
      }, {once:true})
    `)
    await ready("pane.dataset.npDot === 'empty' && hit(field) && !hit(send)", 'empty field')
    clickAt(70, 83)
    await ready('document.activeElement === field', 'empty board focuses editor')
    const [left,right,y] = await pasteBounds()
    if (!(right-left >= 26)) throw Error('paste hit area too narrow')
    const middle = Math.round((left+right)/2)
    clickAt(middle, y)
    await ready("field.textContent === 'trade-off' && hit(send) && list.childElementCount === 0", 'paste without submit')
    if (pastes !== 1) throw Error('unexpected paste count')
    const button = await inspect('const r=send.getBoundingClientRect();return [Math.round(r.x+r.width/2),Math.round(r.y+r.height/2)]')
    clickAt(right, y)
    await ready("field.textContent === 'trade-off' && !list.childElementCount && send.getBoundingClientRect().left >= " + (right+4), 'repeated paste click cannot send')
    clickAt(...button)
    await ready("pane.dataset.npDot === 'read' && list.childElementCount === 1", 'sent turn')
    await inspect("pane.querySelector('[data-np-actions]').remove()")
    await ready("pane.querySelectorAll('[data-np-actions]').length === 1", 'remount after host replacement')
    await inspect("send.setAttribute('aria-label','停止生成');send.textContent='■'")
    await ready("hit(send) && pane.hasAttribute('data-np-busy')", 'stop action while generating')
    await inspect("send.previousElementSibling.remove();field.contentEditable='false'")
    await ready("hit(send) && !hit(field) && pane.dataset.npDot === 'stop'", 'streaming with temporarily disabled editor')
    await inspect("send.setAttribute('aria-label','发送');send.textContent='↑';field.contentEditable='true'")
    await ready("pane.dataset.npDot === 'read'", 'reading after stop is gone')
    await inspect(`
      const answer = document.createElement('div')
      answer.className = 'message-body'
      answer.id = 'explanation'
      answer.textContent = '取舍。想得到一种好处，往往得放弃另一种好处。比如字越大，一屏能放的字越少。'
      list.append(answer)
    `)
    const first = "Math.abs(list.lastElementChild.getBoundingClientRect().top - log.getBoundingClientRect().top) < 2"
    await ready(first + ' && log.clientHeight === 100 && log.getBoundingClientRect().top === 34 && hit(list.lastElementChild)', 'short answer in one view')
    console.log('PASS explicit paste, sent question and short answer visible at 236×134')
    await inspect("list.lastElementChild.append('后续解释。'.repeat(80));log.scrollTop=log.scrollHeight")
    await ready(first, 'first line stays put as answer grows')
    await inspect("log.dispatchEvent(new WheelEvent('wheel',{bubbles:true}));log.scrollTop=log.scrollHeight;list.lastElementChild.append('完整末行')")
    await inspect("return new Promise(r=>requestAnimationFrame(()=>requestAnimationFrame(()=>r(true))))")
    await ready('log.scrollTop > 200', 'manual scrolling has priority')
    await inspect('log.scrollTop += list.lastElementChild.getBoundingClientRect().top - log.getBoundingClientRect().top')
    clickAt(middle,y)
    await ready("document.activeElement === field && hit(field) && "+first, 'ask again without shifting reply')
    clickAt(middle,y,2)
    await inspect("return new Promise(r=>requestAnimationFrame(()=>requestAnimationFrame(()=>r(true))))")
    if (pastes !== 1 || await inspect('return !!field.textContent')) throw Error('double click on title pasted')
    await wc.insertText('还有其他意思吗')
    await ready("pane.dataset.npDot === 'write' && hit(send)", 'follow-up draft')
    await inspect("field.firstElementChild.textContent = ''")
    await ready("pane.dataset.npDot === 'empty'", 'clearing is not sending')
    await inspect(`
      send.addEventListener('click', () => {
        const turn = document.createElement('div')
        turn.innerHTML = '<div data-author-role="user"><div class="message-bubble">再举个例子</div></div>' +
          '<div data-author-role="assistant" id="another"><div class="message-bubble">一屏多放一行，字号就得小一点。</div></div>'
        list.append(turn, document.createElement('div'))
        field.firstElementChild.textContent = ''
      }, {once:true})
      field.firstElementChild.textContent='再举个例子'
    `)
    await ready("hit(send)", 'second send')
    clickAt(...button)
    await ready("pane.dataset.npDot === 'read' && list.lastElementChild.matches(':empty') && hit(pane.querySelector('#another'))", 'grouped question and reply before a spacer')
    await clickAction(49)
    await ready("pane.dataset.npDot === 'empty' && hit(field)", 'ask again from grouped answer')
    await clickAction(17)
    await ready("pane.hasAttribute('data-np-tools') && hit(shell.querySelector('.origin-top button')) && hit(field) && hit(pane.querySelector('.justify-self-start button'))", 'original profile and attachment controls')
    await inspect(`
      const preview = document.createElement('div')
      preview.style.height='110px'
      preview.id='preview'
      preview.innerHTML='<button>×</button>'
      pane.querySelector('.composer-wrap').prepend(preview)
    `)
    await ready('hit(field)', 'tall attachment')
    await inspect("pane.querySelector('#preview button').scrollIntoView({block:'nearest'})")
    await ready("hit(pane.querySelector('#preview button'))", 'remove attachment')
    await inspect("pane.querySelector('#preview').remove()")
    await clickAction(17)
    await ready("!pane.hasAttribute('data-np-tools')", 'close original actions')
    for (const [width,height] of [[184,172],[236,96],[236,134],[236,440],[510,400]]) {
      await showBoard({x:pos.x+24,y:pos.y+24,width,height}, 'question sizing')
      await ready(`innerWidth===${width} && innerHeight===${height} && pane.dataset.npDot === 'empty'`, 'empty composer after resize')
      const [start,end] = await pasteBounds()
      if (!(end-start >= 26)) throw Error('paste hit area after resize')
      await inspect("field.firstElementChild.textContent='可滚动的中文多行草稿'.repeat(20)")
      await ready(`innerWidth===${width} && innerHeight===${height} && hit(send) &&
        document.querySelector('#entry').clientHeight <= 66 && log.clientHeight>=20 &&
        log.getBoundingClientRect().top >= footer.getBoundingClientRect().bottom`, 'long draft ' + width+'x'+height)
      await ready('send.getBoundingClientRect().left >= ' + (end+4), 'separate paste and send at ' + width)
      await inspect("field.firstElementChild.textContent=''")
    }
    await inspect("history.replaceState(null,'','/dots/slow?id=other');field.firstElementChild.textContent=''")
    await ready("pane.dataset.npDot==='empty'", 'different conversation')
    await inspect("history.replaceState(null,'','/dots/slow')")
    console.log('PASS long reply, follow-up, menu, attachment, five editor sizes and route change')
  } finally {
    wc.paste = paste
    // Simulate loss of the isolated enhancement. The CSS-only baseline
    // remains operational, including the 58 px and 32 px paths.
    await wc.executeJavaScriptInIsolatedWorld(1001, [{code:'globalThis.stopQuestionRow?.()'}])
    await inspect(`
      if (window.originalShell) {
        const old = window.originalShell
        old.querySelector('[data-np-actions]')?.remove()
        const main = old.querySelector('main')
        main.removeAttribute('data-np-dot')
        main.removeAttribute('data-np-tools')
        main.style.removeProperty('--np-footer')
        shell.replaceWith(old)
        delete window.originalShell
      }
    `)
  }
}
