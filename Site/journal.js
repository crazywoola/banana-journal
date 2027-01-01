// This is a temporary demo. Never persist notes, include them in a URL or send them anywhere.
const byId = id => document.getElementById(id)
const draft = byId('draft')
const search = byId('search')
const feed = byId('feed')
const film = byId('intro-film')
const playFilm = byId('play-film')
const examples = [
  { zh: '山路拐弯的地方，有一间绿色屋顶的小房子。想在那儿住上一个夏天。 #散步 [[小屋]]',
    en: 'A cottage with a green roof, just around the bend. I could spend a whole summer there. #Walks [[Cottage]]',
    time: '10:28', star: true },
  { zh: '给下篇故事找到了开头。一个人每天都从同一条路经过，却在今天第一次看见那扇窗。 #写作 [[小屋]]',
    en: 'Found the first line for my story. She took the same path every day, but today was the first time she noticed the window. #Writing [[Cottage]]',
    time: '09:12' }
]
const entries = [...examples]
let filter = 'all'
let topic = ''
const requestedLanguage = new URL(location.href).searchParams.get('lang')
const browserLanguage = navigator.languages?.[0] || navigator.language || 'zh'
let english = requestedLanguage === 'en' ||
  (requestedLanguage !== 'zh' && !/^zh(?:-|$)/i.test(browserLanguage))
const t = (zh, en) => english ? en : zh
const content = entry => entry.body ?? t(entry.zh, entry.en)
const tokens = /#([\p{L}\p{M}\p{N}_/-]+)|\[\[([^\]\n]+)\]\]/gu

function icon(name) {
  const ns = 'http://www.w3.org/2000/svg'
  const svg = document.createElementNS(ns, 'svg')
  const use = document.createElementNS(ns, 'use')
  svg.setAttribute('aria-hidden', 'true')
  use.setAttribute('href', '#' + name)
  svg.append(use)
  return svg
}

function topicButton(name, hashtag, sidebar) {
  const button = document.createElement('button')
  button.type = 'button'
  const label = document.createElement('span')
  if (sidebar) {
    button.append(icon(hashtag ? 'hash' : 'link'))
    label.textContent = name
  } else {
    button.className = 'token'
    label.textContent = hashtag ? '#' + name : '[[' + name + ']]'
  }
  button.append(label)
  button.setAttribute('aria-pressed', filter === 'topic' && topic === name)
  button.onclick = () => select('topic', name)
  return button
}

function renderEntry(entry) {
  const row = document.createElement('article')
  const meta = document.createElement('div')
  meta.className = 'entry-info'
  const star = document.createElement('button')
  star.type = 'button'
  star.className = 'save-star'
  star.setAttribute('aria-label', entry.star ? t('取消星标', 'Unstar entry') : t('加星标', 'Star entry'))
  star.setAttribute('aria-pressed', !!entry.star)
  star.append(icon('star'))
  star.onclick = () => {
    entry.star = !entry.star
    const index = [...feed.children].indexOf(row)
    render()
    const target = feed.children[Math.min(index, feed.children.length - 1)]
    const nextStar = target?.querySelector('button') || byId('favorites')
    nextStar.focus({ preventScroll: true })
  }
  meta.append(entry.time, star)
  const text = document.createElement('p')
  const value = content(entry)
  let start = 0
  for (const match of value.matchAll(tokens)) {
    text.append(value.slice(start, match.index), topicButton(match[1] || match[2], !!match[1], false))
    start = match.index + match[0].length
  }
  text.append(value.slice(start))
  row.append(meta, text)
  return row
}

function render() {
  const topics = new Map()
  const shown = []
  const query = search.value.trim().toLowerCase()
  for (const entry of entries) {
    const body = content(entry)
    const names = new Set()
    for (const match of body.matchAll(tokens)) {
      const name = match[1] || match[2]
      topics.set(name, !!match[1])
      names.add(name)
    }
    if (filter === 'favorites' && !entry.star) continue
    if (filter === 'topic' && !names.has(topic)) continue
    if (body.toLowerCase().includes(query)) shown.push(entry)
  }
  byId('topics').replaceChildren(...[...topics].map(([name, tag]) => topicButton(name, tag, true)))
  for (const id of ['all', 'favorites']) {
    byId(id).setAttribute('aria-pressed', id === filter)
    byId(id).querySelector('small').textContent = id === 'all' ? entries.length : entries.filter(e => e.star).length
  }
  const title = filter === 'topic' ? topic : byId(filter).querySelector('span').textContent
  byId('title').textContent = title + ' · ' + shown.length
  feed.replaceChildren(...shown.map(renderEntry))
  if (shown.length === 0) {
    const empty = document.createElement('p')
    empty.className = 'empty'
    empty.textContent = query ? t('没有匹配的记录。', 'No matching entries.') : t('点记录旁的星星，收藏一条日记。', 'Star an entry to keep it here.')
    feed.append(empty)
  }
}

function select(id, name = '') {
  filter = id
  topic = name
  search.value = ''
  render()
  feed.scrollTop = 0
}

function selectSubtitles() {
  // Chinese titles are part of the film. Translate them on the English page.
  for (const option of film.querySelectorAll('track')) {
    option.default = english && option.srclang === 'en'
    option.track.mode = option.default ? 'showing' : 'disabled'
  }
}

function localize() {
  const locale = t('zh-Hans', 'en')
  document.documentElement.lang = locale
  document.title = t('蕉记 · Banana Journal — Mac 与 iPhone 上的 Markdown 日记', 'Banana Journal — Markdown journaling for Mac and iPhone')
  document.querySelector('meta[name="description"]').content = t('蕉记是一款免费开源的原生日记应用。随手写下想法，引用过去的日记，按天保存在自己的 Markdown 文件里。', 'A free, open-source journal for Mac and iPhone. Write a thought, link back to an entry, and keep a Markdown file for each day.')
  for (const node of document.querySelectorAll('[data-en]')) {
    node.dataset.zh ??= node.textContent
    node.textContent = t(node.dataset.zh, node.dataset.en)
  }
  for (const image of document.querySelectorAll('[data-alt]')) {
    image.dataset.zh ??= image.alt
    image.alt = t(image.dataset.zh, image.dataset.alt)
  }
  for (const node of document.querySelectorAll('[data-label]')) {
    node.dataset.original ??= node.getAttribute('aria-label')
    node.setAttribute('aria-label', t(node.dataset.original, node.dataset.label))
    if (node.tagName === 'BUTTON') node.title = node.getAttribute('aria-label')
  }
  for (const link of document.querySelectorAll('.guide:not([href^="#"])')) {
    link.href = 'https://github.com/crazywoola/banana-journal/blob/main/' + t('README.md', 'README.en.md')
  }
  byId('language').href = t('?lang=en', '?lang=zh') + location.hash
  byId('language').lang = t('en', 'zh-Hans')
  byId('language').querySelector('span').textContent = t('EN', '中文')
  byId('card-art').alt = t('卡片示例。同一座桥，每一天的光都不一样。我在河边多站了一会儿，等一只白鹭落下来。',
    'Sample card. The light on this bridge changes every day. I lingered by the river, waiting for an egret to land.')
  selectSubtitles()
  const date = new Date()
  byId('date').textContent = date.toLocaleDateString(locale, { month: 'long', day: 'numeric' })
  byId('weekday').textContent = date.toLocaleDateString(locale, { weekday: 'long' })
  draft.placeholder = t('这一刻，你在想什么？', 'What’s on your mind?')
  search.placeholder = t('搜索记录', 'Search')
  byId('export').title = t('将本页示例和试写内容导出为 Markdown', 'Download all demo entries as Markdown')
  render()
}

// Pages can return the whole MP4 for byte-range requests. A local blob gives
// native players a seekable source without a third-party player or a backend.
function playVideo() {
  film.controls = true
  playFilm.hidden = true
  film.focus({ preventScroll: true })
  film.play().catch(() => {}) // Native controls remain available if another tap is required.
}
function startFilm() {
  if (playFilm.hidden) return playVideo()
  if (playFilm.disabled) return
  playFilm.disabled = true
  const label = byId('play-label')
  label.textContent = t('加载中…', 'Loading…')
  const request = new XMLHttpRequest()
  request.open('GET', film.src)
  request.responseType = 'blob'
  request.onprogress = event => {
    if (event.lengthComputable) label.textContent = Math.floor(100 * event.loaded / event.total) + '%'
  }
  request.onloadend = () => {
    if (request.status === 200 && request.response?.type === 'video/mp4') {
      film.src = URL.createObjectURL(request.response)
    }
    // If the download failed, let the player retry the original URL.
    playVideo()
  }
  request.send()
}
film.controls = false
playFilm.hidden = false
// WebKit can reset subtitle modes when switching the player to the local blob.
film.addEventListener('loadedmetadata', selectSubtitles, { once: true })
document.querySelector('.watch').addEventListener('click', event => {
  if (event.metaKey || event.ctrlKey || event.shiftKey || event.altKey) return
  startFilm()
})
playFilm.addEventListener('click', startFilm)

const roamTabs = [...document.querySelectorAll('[data-roam]')]
function showRoam(tab) {
  for (const item of roamTabs) {
    const active = item === tab
    item.setAttribute('aria-selected', active)
    item.tabIndex = active ? 0 : -1
    byId(item.getAttribute('aria-controls')).hidden = !active
  }
}
for (const tab of roamTabs) {
  tab.onclick = () => showRoam(tab)
  tab.onkeydown = event => {
    if (event.ctrlKey || event.metaKey || event.altKey) return
    const index = roamTabs.indexOf(tab)
    const count = roamTabs.length
    const next = { ArrowLeft: (index + count - 1) % count, ArrowRight: (index + 1) % count, Home: 0, End: count - 1 }
    if (!Object.hasOwn(next, event.key)) return
    event.preventDefault()
    const target = roamTabs[next[event.key]]
    showRoam(target)
    target.focus()
  }
}

const zoom = byId('roam-zoom')
zoom.querySelector('button').onclick = () => zoom.close()
zoom.onclick = event => {
  if (event.target === zoom) zoom.close()
}
for (const link of document.querySelectorAll('.roam-preview')) {
  link.onclick = event => {
    if (!zoom.showModal || event.metaKey || event.ctrlKey || event.altKey || event.shiftKey) return
    event.preventDefault()
    const preview = zoom.querySelector('img')
    const image = link.querySelector('img')
    preview.alt = image.alt
    preview.src = image.getAttribute('src')
    byId('zoom-title').textContent = byId(link.parentElement.getAttribute('aria-labelledby')).textContent.trim()
    zoom.showModal()
    zoom.querySelector('.zoom-image').scrollTo(0, 0)
  }
}

const paperButtons = document.querySelectorAll('[data-paper]')
for (const button of paperButtons) {
  button.addEventListener('click', () => {
    for (const item of paperButtons) item.setAttribute('aria-pressed', item === button)
    byId('card-art').src = 'assets/card-' + button.dataset.paper + '.webp'
  })
}

byId('language').onclick = event => {
  if (event.metaKey || event.ctrlKey || event.shiftKey || event.altKey) return
  event.preventDefault()
  english = !english
  const url = new URL(location.href)
  url.searchParams.set('lang', t('zh', 'en'))
  history.replaceState(null, '', url)
  if (filter === 'topic') filter = 'all'
  localize()
}
for (const id of ['all', 'favorites']) byId(id).onclick = () => select(id)
search.oninput = () => { render(); feed.scrollTop = 0 }
// Leave marked text to the input method and keep the caret on mobile toolbar taps.
let composing = false
const editingButtons = [byId('tag'), byId('topic'), byId('add')]
function setComposing(active) {
  composing = active
  for (const button of editingButtons) button.disabled = active
}
draft.addEventListener('compositionstart', () => setComposing(true))
draft.addEventListener('compositionend', () => setComposing(false))
for (const button of editingButtons) {
  button.onpointerdown = event => {
    if (document.activeElement === draft) event.preventDefault()
  }
}
byId('writer').onsubmit = event => {
  event.preventDefault()
  if (composing) return
  if (!draft.value.trim()) {
    draft.focus()
    return
  }
  const time = new Date().toLocaleTimeString('en-GB', { hour: '2-digit', minute: '2-digit' })
  entries.unshift({ time, body: draft.value.trim() })
  draft.value = ''
  select('all')
  draft.focus({ preventScroll: true })
}
draft.onkeydown = event => {
  if (composing || event.isComposing || event.keyCode === 229) return
  if (event.key === 'Enter' && (event.metaKey || event.ctrlKey)) {
    event.preventDefault()
    byId('writer').requestSubmit()
  } else if (event.metaKey && !event.altKey && !event.shiftKey && event.key.toLowerCase() === 'k') {
    event.preventDefault()
    insertTopic()
  }
}

function editDraft(start, end, replacement, caret, length = 0) {
  if (composing) return
  draft.focus({ preventScroll: true })
  if (draft.value.length - (end - start) + replacement.length > draft.maxLength) return
  draft.setRangeText(replacement, start, end)
  draft.setSelectionRange(caret, caret + length)
}

function insertTopic() {
  if (composing) return
  const { value, selectionStart: start, selectionEnd: end } = draft
  const before = value.slice(0, start)
  const selected = value.slice(start, end)
  if (value.startsWith(']]', end)) {
    if (!selected && /\[\[[^\[\]\n]+$/.test(before)) {
      draft.focus({ preventScroll: true })
      draft.setSelectionRange(end + 2, end + 2)
      return
    }
    if (before.endsWith('[[')) {
      editDraft(start - 2, end + 2, selected, start - 2, selected.length)
      return
    }
  }
  if (selected.startsWith('[[') && selected.endsWith(']]')) {
    editDraft(start, end, selected.slice(2, -2), start, selected.length - 4)
    return
  }
  editDraft(start, end, '[[' + selected + ']]', start + 2, selected.length)
}
byId('tag').onclick = () => {
  const { selectionStart: start, selectionEnd: end } = draft
  editDraft(start, start, '#', end + 1)
}
byId('topic').onclick = insertTopic
byId('export').onclick = () => {
  const markdown = entries.map(item => '## ' + item.time + '\n\n' + content(item) + '\n').join('\n')
  const url = URL.createObjectURL(new Blob([markdown], { type: 'text/markdown;charset=utf-8' }))
  const link = document.createElement('a')
  link.href = url
  link.download = 'banana-journal-demo.md'
  link.click()
  setTimeout(() => URL.revokeObjectURL(url), 1000)
}
function openGuide() {
  const section = location.hash.slice(1)
  if (section === 'iphone' || section === 'own-ai') byId(section).open = true
}
window.addEventListener('hashchange', openGuide)
for (const section of ['iphone', 'own-ai']) {
  document.querySelector('a[href="#' + section + '"]').addEventListener('click', () => { byId(section).open = true })
}
openGuide()
localize()
