// Inlined into the offline-only Electron fixture. On personal devices we
// supply the synthetic word without touching the system pasteboard.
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
        return [pane.dataset.npDot, document.hasFocus(), document.activeElement === field,
          field.contains(getSelection().anchorNode), field.textContent === 'trade-off', list.childElementCount,
          ...[pane,footer,log,send,field,document.querySelector('#entry')].map(el=>{
          const r = el.getBoundingClientRect()
          return [r.x,r.y,r.width,r.height,hit(el)]
        })]
      `)
      throw Error(error.message + ' pastes=' + pastes + ' ' + JSON.stringify(geometry))
    }
  }
  const paste = wc.paste
  const nativePaste = process.env.GITHUB_ACTIONS === 'true' &&
    process.env.NEARPANE_DOT_TEST_PASTE === 'github-hosted'
  if (nativePaste) require('electron').clipboard.writeText('trade-off')
  let pastes = 0
  wc.paste = () => {
    pastes++
    if (nativePaste) paste.call(wc)
    else void wc.insertText('trade-off')
  }
  const painted = () => inspect("return new Promise(r=>requestAnimationFrame(()=>requestAnimationFrame(()=>r(true))))")
  try {
    await ready("innerWidth===236 && innerHeight===134 && pane.dataset.npDot === 'write' && hit(field) && hit(send)", 'first draft and send')
    await inspect(`
      field.firstElementChild.textContent = ''
      list.replaceChildren()
      shell.style.fontFamily = '-apple-system, sans-serif'
      shell.style.color = '#202422'
      shell.style.fontSize = '14px'
      send.setAttribute('aria-label','发送')
      send.parentElement.firstElementChild.setAttribute('aria-label','语音输入')
      field.addEventListener('focus', () => getSelection().selectAllChildren(send), {once:true})
      const received = new Promise(resolve => { shell.acceptWord = resolve })
      send.onclick = async () => {
        const item = document.createElement('div')
        item.className = 'message-body'
        item.dataset.messageId = 'word'
        item.dataset.status = 'sending'
        item.textContent = field.textContent
        list.append(item)
        field.firstElementChild.textContent = ''
        const response = await fetch('/qa-word', {method:'POST', body:item.textContent})
        if (!response.ok) throw Error('unexpected submission')
        const answer = document.createElement('div')
        answer.className = 'message-body'
        answer.id = 'explanation'
        answer.textContent = await response.text()
        await received
        list.append(answer)
        item.dataset.status = 'sent'
      }
    `)
    await ready("pane.dataset.npDot === 'empty' && hit(field) && !hit(send)", 'empty field')
    await ready('document.activeElement !== field', 'paste starts outside the editor')
    const [left,right,y] = await pasteBounds()
    if (!(right-left >= 26)) throw Error('paste hit area too narrow')
    const middle = Math.round((left+right)/2)
    clickAt(middle, y)
    await ready("document.activeElement === field && field.textContent === 'trade-off' && hit(send) && list.childElementCount === 0", 'paste without submit')
    if (pastes !== 1) throw Error('unexpected paste count')
    const button = await inspect('const r=send.getBoundingClientRect();return [Math.round(r.x+r.width/2),Math.round(r.y+r.height/2)]')
    clickAt(right, y)
    await painted()
    await ready("field.textContent === 'trade-off' && !list.childElementCount && send.getBoundingClientRect().left >= " + (right+4), 'repeated paste click cannot send')
    clickAt(...button)
    await ready("list.firstElementChild?.dataset.status === 'sending'", 'submitted word')
    await painted()
    await ready("pane.dataset.npDot === 'empty' && hit(field)", 'editor remains while send is pending')
    await inspect("shell.acceptWord()")
    await ready("pane.dataset.npDot === 'empty' && hit(field) && list.childElementCount === 2 && list.lastElementChild.textContent.startsWith('取舍。')", 'loopback response')
    await inspect("send.onclick = null")
    console.log('PASS one word round trip using ' + (nativePaste ? 'native clipboard' : 'synthetic insertion'))
    await inspect("pane.querySelector('[data-np-actions]').remove()")
    await ready("pane.querySelectorAll('[data-np-actions]').length === 1", 'remount after host replacement')
    await inspect("send.setAttribute('aria-label','停止生成');send.textContent='■'")
    await ready("hit(send) && hit(send.previousElementSibling) && hit(field) && pane.dataset.npDot === 'write' && pane.hasAttribute('data-np-busy')", 'stop action while generating')
    await inspect("send.previousElementSibling.remove();field.contentEditable='false'")
    await ready("hit(send) && hit(field) && pane.dataset.npDot === 'write'", 'streaming with temporarily disabled editor')
    await inspect("send.setAttribute('aria-label','发送');send.textContent='↑'")
    await ready("hit(field) && !pane.hasAttribute('data-np-busy') && !field.isContentEditable", 'provider controls editing after stop')
    await inspect(`
      field.contentEditable = 'true'
      field.replaceWith(field.cloneNode(true))
      list.firstElementChild.replaceWith(list.firstElementChild.cloneNode(true))
    `)
    await painted()
    await ready("pane.dataset.npDot === 'empty' && hit(field) && list.firstElementChild.textContent === 'trade-off'", 'native editor and question after remount')
    await ready('log.clientHeight === 100 && log.getBoundingClientRect().top === 34 && hit(list.firstElementChild) && hit(list.lastElementChild)', 'short answer in one view')
    console.log('PASS explicit paste, sent question and short answer visible at 236×134')
    await inspect("list.lastElementChild.append('后续解释。'.repeat(80));log.scrollTop=215")
    await painted()
    await inspect("list.lastElementChild.append('完整末行')")
    await painted()
    await ready('Math.abs(log.scrollTop - 215) < 1', 'manual scrolling has priority')
    await inspect("log.scrollTop=log.scrollHeight")
    await ready('log.scrollTop > 215 && Math.abs(log.scrollHeight-log.clientHeight-log.scrollTop)<1', 'full reply reachable')
    clickAt(24,y)
    await ready("document.activeElement === field && hit(field) && Math.abs(log.scrollHeight-log.clientHeight-log.scrollTop)<1", 'follow-up without shifting reply')
    if (pastes !== 1 || await inspect('return !!field.textContent')) throw Error('focusing editor pasted')
    await wc.insertText('还有其他意思吗')
    await ready("pane.dataset.npDot === 'write' && hit(send)", 'follow-up draft')
    await inspect("field.firstElementChild.textContent = ''")
    await ready("pane.dataset.npDot === 'empty'", 'clearing is not sending')
    await inspect(`
      send.addEventListener('click', () => {
        const old = list.firstElementChild.cloneNode(true)
        list.prepend(old)
        field.firstElementChild.textContent = ''
      }, {once:true})
      field.firstElementChild.textContent='trade-off'
    `)
    await ready("hit(send)", 'repeat an earlier word')
    clickAt(...button)
    await painted()
    await ready("list.childElementCount === 3 && pane.dataset.npDot === 'empty' && hit(field)", 'prepended history is not a send')
    await inspect(`
      const row = document.createElement('div')
      row.className = 'message-body'
      row.dataset.messageStatus = 'pending'
      row.textContent = 'trade-off'
      list.append(row)
    `)
    await painted()
    await ready("pane.dataset.npDot === 'empty'", 'unconfirmed message')
    await inspect("field.firstElementChild.textContent='下一条未发送'")
    await ready("pane.dataset.npDot === 'write' && hit(send)", 'new draft while previous submission pending')
    await inspect("list.lastElementChild.dataset.messageStatus='failed'")
    await painted()
    await ready("pane.dataset.npDot === 'write' && hit(field) && field.textContent === '下一条未发送' && list.childElementCount === 4", 'failure leaves the new draft intact without retry')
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
    await ready("pane.dataset.npDot === 'empty' && list.lastElementChild.matches(':empty') && !!pane.querySelector('#another')", 'grouped question and reply before a spacer')
    await inspect('log.scrollTop=log.scrollHeight')
    await ready("hit(pane.querySelector('#another'))", 'grouped reply reachable')
    clickAt(24,y)
    await ready("pane.dataset.npDot === 'empty' && hit(field) && document.activeElement === field", 'ask again from grouped answer')
    await inspect("field.dispatchEvent(new KeyboardEvent('keydown',{key:'Escape',bubbles:true}))")
    await ready("pane.dataset.npDot === 'empty' && hit(field)", 'escape keeps editor available')
    await inspect("pane.querySelector('[data-author-role=user]').dataset.status='failed'")
    await ready("pane.dataset.npDot === 'empty' && hit(field) && !pane.style.getPropertyValue('--np-tail')", 'a late rejection leaves editor available')
    console.log('PASS message remount, duplicate history, pending and failed sends')
    await inspect("list.replaceChildren(); field.blur()")
    clickAt(70,83)
    await ready('document.activeElement === field', 'empty board focuses editor')
    // A native Enter during composition can coincide with a clearing editor
    // and a matching DOM change. Neither event confirms a submission.
    await inspect(`
      field.firstElementChild.textContent = '取舍'
      field.dispatchEvent(new CompositionEvent('compositionstart', {bubbles:true}))
      field.addEventListener('keydown', e => {
        if (e.key !== 'Enter') return
        e.preventDefault()
        const item = document.createElement('div')
        item.className = 'message-body'
        item.textContent = field.textContent
        list.append(item)
        field.firstElementChild.textContent = ''
        field.dispatchEvent(new CompositionEvent('compositionend', {bubbles:true}))
      }, {once:true})
    `)
    for (const type of ['keyDown','keyUp']) wc.sendInputEvent({type,keyCode:'Enter'})
    await ready("list.firstElementChild?.textContent === '取舍'", 'composition Enter observed')
    await painted()
    await ready("pane.dataset.npDot === 'empty' && hit(field)", 'composition Enter is not a send')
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
    await inspect(`
      send.onclick = () => {
        const item = document.createElement('div')
        item.className = 'message-body'
        item.textContent = field.textContent
        list.append(item)
        field.firstElementChild.textContent = ''
      }
      field.firstElementChild.textContent = '相同开头'.repeat(45) + '甲'
    `)
    await ready("hit(send)", 'draft before route change')
    clickAt(...await inspect("const b=send.getBoundingClientRect();return [Math.round(b.x+b.width/2),Math.round(b.y+b.height/2)]"))
    await ready("pane.dataset.npDot==='empty' && hit(field) && list.lastElementChild.textContent.endsWith('甲')", 'full question in transcript')
    await inspect("list.lastElementChild.textContent='相同开头'.repeat(45) + '乙'")
    await ready("pane.dataset.npDot==='empty' && hit(field) && !pane.style.getPropertyValue('--np-tail')", 'in-place question replacement leaves editor intact')
    await inspect("field.firstElementChild.textContent='重问'")
    await ready("hit(send)", 'send after in-place replacement')
    clickAt(...await inspect("const b=send.getBoundingClientRect();return [Math.round(b.x+b.width/2),Math.round(b.y+b.height/2)]"))
    await ready("pane.dataset.npDot==='empty' && hit(field) && list.lastElementChild.textContent === '重问'", 'replacement does not disable later questions')
    await inspect("history.replaceState(null,'','/dots/slow?id=other')")
    await ready("pane.dataset.npDot==='empty' && !pane.style.getPropertyValue('--np-tail')", 'different conversation')
    await inspect("history.replaceState(null,'','/dots/slow')")
    console.log('PASS long reply, follow-up, menu, attachment, five editor sizes and route change')
  } finally {
    wc.paste = paste
  }
}
