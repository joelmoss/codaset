// Milkdown, set up to read and write Markdown the way Components::Markdown shows it. Loaded by
// ns.js when an editor starts, so a page nobody writes on never fetches it.
import {
  Editor, defaultValueCtx, editorViewCtx, editorViewOptionsCtx, remarkCtx, remarkStringifyOptionsCtx,
  rootCtx
} from '@milkdown/kit/core'
import {
  bulletListSchema, commonmark, createCodeBlockCommand, getCommonmarkFormat, hardbreakSchema,
  headingSchema, imageSchema, listItemSchema, linkSchema, remarkPreserveEmptyLinePlugin,
  removeLinkCommand, setLinkCommand, toggleBlockquoteCommand, toggleBulletListCommand,
  toggleEmphasisCommand, toggleInlineCodeCommand, toggleList, toggleOrderedListCommand,
  toggleStrongCommand, turnIntoTextCommand, wrapInHeadingCommand
} from '@milkdown/kit/preset/commonmark'
import { gfm, strikethroughSchema, toggleStrikethroughCommand } from '@milkdown/kit/preset/gfm'
import { clipboard } from '@milkdown/kit/plugin/clipboard'
import { history } from '@milkdown/kit/plugin/history'
import { trailing } from '@milkdown/kit/plugin/trailing'
import { InputRule } from '@milkdown/kit/prose/inputrules'
import { AllSelection, Plugin, Selection, TextSelection } from '@milkdown/kit/prose/state'
import {
  $command, $inputRule, $prose, $view, callCommand, getMarkdown, replaceAll
} from '@milkdown/kit/utils'
import { defaultHandlers } from 'mdast-util-to-markdown'

// Components::Markdown shows a "#" as an h3, under the page's own headings, so this does too.
const HEADING_LEVELS_DOWN = 2
// What the heading button makes: "##", a section of the text.
const HEADING_LEVEL = 2

const ADDRESS = /(https?:\/\/[^\s<>|]+)/
const ONLY_ADDRESS = /^(https?:\/\/|www\.)[^\s<>|]+$/i

// ── Writing Markdown ────────────────────────────────────────────────────────────────────────────

// An address on its own is a link wherever it is shown, so it is written as it was typed, neither
// wrapped in <> nor with the backslashes that would stop it being one.
//
// Spaces at either end of a line mean nothing, and would be written as "&#x20;" to keep them.
function text(node, parent, state, info) {
  let { value } = node
  if (info.before === '\n') value = value.replace(/^[ \t]+/, '')
  if (info.after === '\n') value = value.replace(/[ \t]+$/, '')
  const parts = value.split(ADDRESS)
  return parts.map((part, index) => {
    if (index % 2) return part

    const before = index ? parts[index - 1].at(-1) : info.before
    const after = index < parts.length - 1 ? 'h' : info.after
    return state.safe(part, { ...info, before, after }).replace(/(\w)\\([@.])(?=\w)/g, '$1$2')
  }).join('')
}

function link(node, parent, state, info) {
  const { url, title, children: [child, ...rest] } = node
  const typed = child?.type === 'text' ? child.value : ''
  const alone = !rest.length && !title && /^\s?$/.test(info.before) && /^\s?$/.test(info.after)
  return alone && linksItself(typed, url) ? typed : defaultHandlers.link(node, parent, state, info)
}

// An email address does too, and a site named without its scheme. A space ends an address where it
// is shown, and punctuation after it, or a bracket it didn't open, is left out of the link.
function linksItself(typed, url) {
  if (/[\s<>|]|[?!.,:;*_~'"]$/.test(typed)) return false
  if (typed.endsWith(')') && typed.split(')').length > typed.split('(').length) return false
  if (/^https?:\/\//.test(typed)) return url === typed
  return url === `mailto:${typed}` || (typed.startsWith('www.') && url === `http://${typed}`)
}
link.peek = defaultHandlers.link.peek

// A new line is a line break here, so it needs no backslash. The default answers a space, or nothing
// after one, where a new line would end the block, as in a heading or a table's cell.
function lineBreak(...args) {
  const written = defaultHandlers.break(...args)
  return written === '\\\n' ? '\n' : written
}

// Lines left empty between paragraphs would only pile up blank ones.
function root(node, ...rest) {
  const children = node.children.filter(it => it.type !== 'paragraph' || !it.children.every(isSpace))
  return defaultHandlers.root({ ...node, children: children.flatMap(breaksOutside) }, ...rest)
}

const isSpace = ({ type, value }) => type === 'text' && !value.trim()

// "**" can't stand beside a new line, so a break at either end of bold text, as pasted text can
// have, goes outside it.
function breaksOutside(node) {
  if (!node.children) return [node]

  const children = node.children.flatMap(breaksOutside)
  if (!['strong', 'emphasis', 'delete'].includes(node.type)) return [{ ...node, children }]

  const isWritten = it => it.type !== 'break' && !isSpace(it)
  const start = children.findIndex(isWritten)
  const end = children.findLastIndex(isWritten) + 1
  if (!end) return children
  return [
    ...children.slice(0, start), { ...node, children: children.slice(start, end) }, ...children.slice(end)
  ]
}

const STRINGIFY = { bullet: '-', rule: '-', handlers: { root, text, link, break: lineBreak } }

// ── Showing it ──────────────────────────────────────────────────────────────────────────────────

// No ids: a heading called Comments would take the page's own #comments.
const heading = headingSchema.extendSchema(schema => ctx => ({
  ...schema(ctx),
  toDOM: ({ attrs: { level } }) =>
    [`h${Math.min(level + HEADING_LEVELS_DOWN, 6)}`, { 'data-level': level }, 0],
  parseDOM: [1, 2, 3, 4, 5, 6].map(level => ({
    tag: `h${level}`,
    getAttrs: element => ({ level: Number(element.dataset.level) || level })
  }))
}))

const hardbreak = hardbreakSchema.extendSchema(schema => ctx => ({
  ...schema(ctx),
  toDOM: ({ attrs }) => ['br', { 'data-is-inline': attrs.isInline }]
}))

// Named and never loaded, as Components::Markdown does: loading it tells its host who is looking.
const image = imageSchema.extendSchema(schema => ctx => ({
  ...schema(ctx),
  toDOM: ({ attrs: { src, alt, title } }) =>
    ['span', { 'data-image': '', 'data-src': src, 'data-alt': alt, 'data-title': title }, alt || src],
  parseDOM: [
    {
      tag: 'span[data-image]',
      getAttrs: ({ dataset }) => ({ src: dataset.src, alt: dataset.alt, title: dataset.title })
    },
    ...schema(ctx).parseDOM
  ]
}))

// A task's box is a real checkbox, for the keyboard and a screen reader.
const listItem = $view(listItemSchema.node, () => (initial, view, getPos) => {
  let node = initial
  const task = node.attrs.checked != null
  const dom = document.createElement('li')
  const contentDOM = task ? dom.appendChild(document.createElement('div')) : dom
  const box = task && dom.insertBefore(document.createElement('input'), contentDOM)
  const show = () => {
    if (!box) return
    box.checked = node.attrs.checked
    box.setAttribute('aria-label', node.firstChild.textContent)
  }
  if (box) {
    box.type = 'checkbox'
    box.contentEditable = 'false'
    box.addEventListener('change', () => {
      view.dispatch(view.state.tr.setNodeAttribute(getPos(), 'checked', box.checked))
    })
  }
  show()
  return {
    dom,
    contentDOM,
    update(next) {
      if (next.type !== node.type || (next.attrs.checked != null) !== task) return false
      node = next
      show()
      return true
    },
    stopEvent: event => event.target === box,
    ignoreMutation: ({ target }) => target !== dom && !contentDOM.contains(target)
  }
})

// ── Typing ──────────────────────────────────────────────────────────────────────────────────────

// An address becomes a link as soon as a space ends it.
const linkTyped = $inputRule(ctx => new InputRule(/(?:^|\s)(https?:\/\/[^\s<>|]+)\s$/, (state, match, start, end) => {
  const type = linkSchema.type(ctx)
  const from = end - match[1].length
  if (state.doc.rangeHasMark(from, end, type)) return null

  return state.tr.addMark(from, end, type.create({ href: match[1] })).insertText(' ', end)
    .removeMark(end, end + 1, type)
}))

// Pasted over some words, an address links them. Over another address it takes its place, or the
// text would name one site and open another. Where there can be no link, as in a code block, it is
// pasted like any other text.
function pasteLink(view, event) {
  const address = event.clipboardData?.getData('text/plain').trim() ?? ''
  const { doc, schema, tr } = view.state
  const { $from, $to, from, to, empty } = textSelection(view.state)
  if (empty || address.replace(ADDRESS, '') !== '' || !address) return false

  const link = schema.marks.link.create({ href: address })
  const selected = doc.textBetween(from, to, '\n', '\n')
  const old = selected.trim()
  const replaces = ONLY_ADDRESS.test(old) && $from.sameParent($to) &&
    $from.parent.type.allowsMarkType(link.type)
  if (replaces) {
    const start = from + selected.indexOf(old)
    tr.replaceWith(start, start + old.length, schema.text(address, link.addToSet($from.marks())))
  } else {
    tr.addMark(from, to, link)
  }
  if (!tr.docChanged) return false

  view.dispatch(tr)
  return true
}

const toggleTasksCommand = $command('ToggleTasks', ctx => () => toggleList(listItemSchema.type(ctx), {
  listType: bulletListSchema.type(ctx),
  convertList: false,
  isKind: item => item.attrs.checked != null,
  itemAttrs: item => ({ ...item.attrs, checked: item.attrs.checked ?? false })
}))

// Select All selects the document rather than its text, so there is no block to act on.
function textSelection({ doc, selection }) {
  if (!(selection instanceof AllSelection)) return selection
  return TextSelection.between(doc.resolve(0), doc.resolve(doc.content.size))
}

// The Markdown with a blank for each letter that isn't shown, such as a link's address or a list's
// marker, so that what is left keeps its place. `tree` is the Markdown parsed.
function shownIn(markdown, tree) {
  const letters = markdown.split('')
  const hide = (from, to) => { if (to > from) letters.fill('\0', from, to) }
  const visit = ({ type, children, position }) => {
    if (!position) return

    const [start, end] = [position.start.offset, position.end.offset]
    if (children) {
      // An address found in plain text has no position, nor has the text around it: all of it shows.
      let shown = start
      for (const child of children) {
        if (child.position && shown != null) hide(shown, child.position.start.offset)
        shown = child.position?.end.offset
        visit(child)
      }
      if (shown != null) hide(shown, end)
    } else if (type === 'code') {
      const fence = /^(`{3,}|~{3,}).*\n?/.exec(markdown.slice(start, end))
      if (fence) hide(start, start + fence[0].length)
    } else if (type !== 'text' && type !== 'inlineCode') {
      hide(start, end)
    }
  }
  visit(tree)
  return letters.join('')
}

// Where a place in the Markdown is in the text it makes. The text is what the Markdown shows, so its
// letters are found there in the same order.
function placeOf(offset, markdown, shown, doc) {
  let read = 0
  let before, after
  doc.descendants((node, pos) => {
    if (after != null) return false
    if (!node.isText) return true

    for (let index = 0; index < node.text.length; index++) {
      const found = shown.indexOf(node.text[index], read)
      if (found < 0) continue
      if (found >= offset) {
        after = pos + index
        return false
      }
      read = found + 1
      before = pos + index + 1
    }
    return false
  })
  // Past a new line, it is at the start of what follows rather than the end of what came before.
  const onNextLine = before == null || markdown.slice(read, offset).includes('\n')
  return (onNextLine ? after : before) ?? before ?? doc.content.size
}

// ── The editor ──────────────────────────────────────────────────────────────────────────────────

// `onChange` is given the Markdown whenever the text changes, and `onSelect` the formats at the
// caret, by command. Text that is back as it was given answers what was given, to the letter, so
// opening a description and changing nothing is never an edit.
export async function createEditor({ root, markdown, attributes, onChange, onSelect }) {
  let given, asGiven, editor

  const watch = $prose(() => new Plugin({
    view: () => ({
      update(view, before) {
        if (!editor) return
        if (!view.state.doc.eq(before.doc)) onChange(read())
        onSelect(format())
      }
    })
  }))

  const milkdown = await Editor.make().config(ctx => {
    ctx.set(rootCtx, root)
    ctx.set(defaultValueCtx, markdown)
    ctx.set(editorViewOptionsCtx, { attributes, handlePaste: pasteLink })
    ctx.update(remarkStringifyOptionsCtx, options => ({
      ...options, ...STRINGIFY, handlers: { ...options.handlers, ...STRINGIFY.handlers }
    }))
  })
    // An empty line has no Markdown of its own. This plugin would write it as "<br />", which the
    // card page shows as it stands.
    .use(commonmark.filter(plugin => !remarkPreserveEmptyLinePlugin.includes(plugin)))
    .use([heading, hardbreak, image].flat())
    .use(gfm).use([listItem, toggleTasksCommand, linkTyped, watch].flat())
    .use(history).use(clipboard).use(trailing)
    .create()

  const view = () => milkdown.action(ctx => ctx.get(editorViewCtx))
  const written = () => milkdown.action(getMarkdown()).trimEnd()

  function read() {
    if (isBlank(view().state.doc)) return ''
    const now = written()
    return now === asGiven ? given : now
  }

  function remember(text) {
    given = text
    asGiven = written()
  }

  function format() {
    const { state } = view()
    // Setting a selection, even the same one, forgets a format turned on for the next letter typed.
    const all = state.selection instanceof AllSelection
    const at = all ? state.apply(state.tr.setSelection(textSelection(state))) : state
    const { strong, emphasis, inlineCode, link: linked, block, headingLevel, list, blockquote } =
      milkdown.action(ctx => getCommonmarkFormat(ctx, at))
    const { $from, from, to, empty } = at.selection
    const strike = milkdown.action(ctx => strikethroughSchema.type(ctx))
    const task = $from.node(Math.max($from.depth - 1, 0)).attrs.checked != null
    return {
      heading: headingLevel != null,
      bold: strong,
      italic: emphasis,
      strike: empty ? !!strike.isInSet(at.storedMarks || $from.marks()) : at.doc.rangeHasMark(from, to, strike),
      link: linked?.href ?? null,
      bullets: list === 'bullet' && !task,
      numbers: list === 'ordered' && !task,
      tasks: task,
      quote: blockquote,
      code: inlineCode,
      code_block: block === 'code_block'
    }
  }

  // The commands that are not a plain toggle, by what is there now.
  const commands = {
    heading: on => [wrapInHeadingCommand.key, on ? 0 : HEADING_LEVEL],
    bold: () => [toggleStrongCommand.key],
    italic: () => [toggleEmphasisCommand.key],
    strike: () => [toggleStrikethroughCommand.key],
    link: (on, href) => (href ? [setLinkCommand.key, { href }] : [removeLinkCommand.key]),
    bullets: () => [toggleBulletListCommand.key],
    numbers: () => [toggleOrderedListCommand.key],
    tasks: () => [toggleTasksCommand.key],
    quote: () => [toggleBlockquoteCommand.key],
    code: () => [toggleInlineCodeCommand.key],
    code_block: on => [on ? turnIntoTextCommand.key : createCodeBlockCommand.key]
  }

  editor = {
    format,
    // Nothing in it, not even a list waiting for its first word.
    isUntouched: () => view().state.doc.content.content.every(it => it.type.name === 'paragraph' && !it.childCount),
    // Whether the command could act where the caret is.
    run(command, payload) {
      const { state, dispatch } = view()
      if (state.selection instanceof AllSelection) dispatch.call(view(), state.tr.setSelection(textSelection(state)))
      return milkdown.action(callCommand(...commands[command](format()[command], payload)))
    },
    setMarkdown(text) {
      milkdown.action(replaceAll(text, true))
      remember(text)
      onChange(read())
    },
    focus() {
      view().dispatch(view().state.tr.setSelection(Selection.atEnd(view().state.doc)).scrollIntoView())
      view().focus()
    },
    // Focus with the selection a field of this Markdown had.
    focusAt(markdown, start, end) {
      if (start >= markdown.length) return this.focus()

      const { doc, tr } = view().state
      const shown = shownIn(markdown, milkdown.action(ctx => ctx.get(remarkCtx).parse(markdown)))
      const [from, to] = [start, end].map(offset => doc.resolve(placeOf(offset, markdown, shown, doc)))
      view().dispatch(tr.setSelection(TextSelection.between(from, to)).scrollIntoView())
      view().focus()
    },
    // Back to where the caret was.
    refocus: () => view().focus(),
    destroy: () => milkdown.destroy()
  }
  remember(markdown)
  return editor
}

// Nothing to read: no words, and nothing that stands for something, such as an image or a rule.
function isBlank(doc) {
  if (doc.textContent.trim()) return false

  let blank = true
  doc.descendants(node => {
    if (node.isLeaf && !node.isText && node.type.name !== 'hardbreak') blank = false
    return blank
  })
  return blank
}
