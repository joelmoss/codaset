// The Morphlex wrapper. Everything in here is "don't clobber the user" policy — the morphing
// itself is one library call.
//
// Morphlex (https://github.com/yippee-fun/morphlex) matches nodes by id, then by `name`, `href` or
// `src`, then by tag, and moves the fewest it can with `Element.moveBefore()` where the browser has
// it, so a card moving between columns keeps focus and running transitions — provided the nodes
// carry stable ids. That is what the ids on Components::Kanban::Board are for. It keeps focus,
// caret and selection on the focused element always, with no option to set.
//
// `preserveChanges` is what it adds over Idiomorph: a form control the user has changed keeps its
// value whether or not it still has focus, and the `open` state of a <details> or <dialog> is left
// alone. It only recognises a control by its `id` or `name`; one with neither is replaced when its
// markup changes, losing what was typed. Every form field here has a name or an id, as it should.
//
// Morphlex has no permanent-node concept and no notion of attributes that only client JS sets, so
// `data-sync-preserve`, `data-sync-dirty`, `data-landed` and `data-sync-client-attrs` stay ours,
// on its hooks. Note its attribute hook takes the element first: `(element, name, newValue)`.
import { morphInner } from 'morphlex'

const OPTIONS = {
  preserveChanges: true,
  beforeNodeVisited: (fromNode) => keepNode(fromNode),
  beforeNodeRemoved: keepNode,
  beforeAttributeUpdated: keepAttribute
}

export async function morph(host, html, { viewTransition = true } = {}) {
  const scrollers = captureScroll(host)
  // Only the host's children are morphed: a morph must never replace the <sync-stream> itself.
  // Replacing it would run disconnectedCallback mid-flight and tear down the socket and sequencer
  // driving the very morph in progress. `morphInner` wants one element of the host's own tag, so
  // the fragment's inner HTML goes back inside one.
  const tag = host.localName
  const run = () => morphInner(host, `<${tag}>${html}</${tag}>`, OPTIONS)

  if (viewTransition && canViewTransition()) {
    const transition = document.startViewTransition(run)

    // Two promises, and they fail for different reasons. `finished` rejects when the *animation*
    // is skipped or interrupted — another transition starting, a tab going to the background —
    // which is not an error and is swallowed. `updateCallbackDone` rejects only when `run` itself
    // threw, and that one has to propagate: awaiting `finished` alone made a failed morph
    // indistinguishable from a successful one, which is exactly what let the sequencer adopt heads
    // for a DOM that was never updated.
    //
    // Awaiting the update rather than the animation also means callers resolve when the DOM is
    // correct, not when the last frame has painted.
    transition.finished.catch(() => {})
    await transition.updateCallbackDone
  } else {
    run()
  }

  // Restored inside rAF, not synchronously: while removals have transiently collapsed the
  // container its scrollHeight is smaller than the offset being restored, and the browser clamps
  // it to 0 — the list silently jumps to the top on every update.
  requestAnimationFrame(() => restoreScroll(scrollers))
}

function canViewTransition() {
  return (
    typeof document.startViewTransition === 'function' &&
    !globalThis.matchMedia?.('(prefers-reduced-motion: reduce)').matches
  )
}

// Returns false to tell Morphlex to leave this node alone. Used for both morph and removal: a
// node worth preserving is worth not deleting either.
function keepNode(node) {
  if (node.nodeType !== Node.ELEMENT_NODE) return true

  // An open dialog is the user's current task. Removing it mid-morph is the rudest thing this code
  // could do.
  if (node.matches('dialog[open]')) return false

  if (node.hasAttribute('data-sync-preserve')) return false

  // A field the user has typed into but not submitted. A stale field beats an eaten keystroke:
  // they can resubmit, they cannot retype what vanished.
  if (node.hasAttribute('data-sync-dirty')) return false

  return true
}

function keepAttribute(element, name) {
  // `open` is user state, not server state. Morphing it shut collapses the <details> someone just
  // expanded, or closes a dialog out from under them.
  if (name === 'open' && element.matches?.('details, dialog')) return false

  if (name === 'value' && element === document.activeElement) return false

  // `data-landed` is the ring the board paints on the card you just dropped. That drop's own
  // write is what triggers this morph, so without this the refetch strips the attribute partway
  // through the animation and the highlight dies on exactly the path it exists for. Client state,
  // like the two above it: the server never renders it and has no opinion about it.
  if (name === 'data-landed') return false

  // Attributes an element's own JavaScript owns, named on the element:
  // `data-sync-client-attrs="aria-expanded style"`. A dropdown that opens by setting
  // `aria-expanded`, or positions its menu with an inline `style`, would otherwise be shut or
  // thrown to the corner by every morph, because the server renders it closed and unpositioned.
  // One generic rule rather than a line here per component (`pui-dropdown` positions its menu
  // with Floating UI the same way). Components whose state is native — popover, dialog, form
  // values — need none of this.
  if (element.dataset?.syncClientAttrs?.split(' ').includes(name)) return false

  return true
}

function captureScroll(host) {
  return Array.from(host.querySelectorAll('[data-sync-scroll]'))
    .filter((element) => element.id)
    .map((element) => ({ id: element.id, top: element.scrollTop, left: element.scrollLeft }))
}

function restoreScroll(scrollers) {
  for (const { id, top, left } of scrollers) {
    const element = document.getElementById(id)
    if (!element) continue
    element.scrollTop = top
    element.scrollLeft = left
  }
}

// Marks a field the user has edited, so a morph leaves it alone until the form is sent or reset.
// One delegated listener per host rather than one per field, so fields arriving in a later morph
// are covered without rebinding anything.
//
// Returns a function that removes the listeners — call it from disconnectedCallback.
export function watchDirty(host) {
  const markDirty = (event) => {
    event.target.closest?.('input, textarea, select')?.setAttribute('data-sync-dirty', '')
  }

  const clearDirty = (event) => {
    const scope = event.target.closest?.('form') ?? host
    scope.querySelectorAll('[data-sync-dirty]').forEach((field) => {
      field.removeAttribute('data-sync-dirty')
    })
  }

  host.addEventListener('input', markDirty)
  host.addEventListener('submit', clearDirty)
  host.addEventListener('reset', clearDirty)

  return () => {
    host.removeEventListener('input', markDirty)
    host.removeEventListener('submit', clearDirty)
    host.removeEventListener('reset', clearDirty)
  }
}
