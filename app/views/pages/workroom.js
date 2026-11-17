// Shared by every block below.
const reducedMotion = window.matchMedia('(prefers-reduced-motion: reduce)')
const clamp = (n) => Math.min(1, Math.max(0, n))

// Runs `update` now, then at most once a frame while the page scrolls or resizes. `onResize`
// runs first on a resize, for measurements that only change with the layout.
const onScrollFrame = (update, onResize) => {
  let ticking = false
  const frame = () => {
    ticking = false
    update()
  }
  const request = () => {
    if (ticking) return
    ticking = true
    requestAnimationFrame(frame)
  }
  window.addEventListener('scroll', request, { passive: true })
  window.addEventListener('resize', () => {
    onResize?.()
    request()
  })
  update()
}

// How far an element's top has moved from `start` to `end` down the viewport (each a fraction
// of its height), from 0 to 1.
const scrollProgress = (el, start, end) => {
  const from = window.innerHeight * start
  const to = window.innerHeight * end
  return clamp((from - el.getBoundingClientRect().top) / (from - to))
}

const environmentHeadline = document.querySelector('[data-environment-headline]')

if (environmentHeadline) {
  // "It’s your" holds still, so every line is a whole sentence; only the acronym and the word
  // it stands for change. The last line is the one it settles on.
  const acronym = environmentHeadline.querySelector('[data-environment-acronym]')
  const descriptor = environmentHeadline.querySelector('[data-environment-descriptor]')
  const changingParts = [acronym, descriptor]
  const environments = [
    { acronym: 'IDE', descriptor: 'Integrated' },
    { acronym: 'ADE', descriptor: 'Agent' },
    { acronym: 'TDE', descriptor: 'Terminal' },
    { acronym: 'EDE', descriptor: 'Everything' },
  ]
  let environmentIndex = 0
  let isVisible = true
  let timer

  const setEnvironment = ({ acronym: nextAcronym, descriptor: nextDescriptor }) => {
    acronym.textContent = nextAcronym
    descriptor.textContent = nextDescriptor
  }

  // A reader who has asked for less motion gets the line the rotation settles on, straight away,
  // rather than the first one held forever.
  if (reducedMotion.matches) {
    environmentIndex = environments.length - 1
    setEnvironment(environments[environmentIndex])
  }

  const animateParts = (keyframes, options) => Promise.all(
    changingParts.map((part) => part.animate(keyframes, options).finished),
  )

  // One pass, then it settles on the last line, the punchline, rather than cycling forever. Each
  // word holds for HOLD, then swaps in 480ms: three swaps finish inside five seconds, so the
  // motion stops on its own before WCAG 2.2.2 would ask for a pause control.
  const HOLD = 1100
  const settled = () => environmentIndex === environments.length - 1

  const scheduleNextEnvironment = () => {
    window.clearTimeout(timer)
    if (settled() || reducedMotion.matches || document.hidden || !isVisible) return

    timer = window.setTimeout(async () => {
      await animateParts([
        { opacity: 1, filter: 'blur(0)', transform: 'translateY(0)' },
        { opacity: 0, filter: 'blur(7px)', transform: 'translateY(-0.14em)' },
      ], { duration: 160, easing: 'cubic-bezier(0.4, 0, 1, 1)', fill: 'forwards' })

      environmentIndex = (environmentIndex + 1) % environments.length
      setEnvironment(environments[environmentIndex])

      await animateParts([
        { opacity: 0, filter: 'blur(7px)', transform: 'translateY(0.14em)' },
        { opacity: 1, filter: 'blur(0)', transform: 'translateY(0)' },
      ], { duration: 320, easing: 'cubic-bezier(0.16, 1, 0.3, 1)', fill: 'forwards' })

      scheduleNextEnvironment()
    }, HOLD)
  }

  const visibilityObserver = new IntersectionObserver(([entry]) => {
    isVisible = entry.isIntersecting
    scheduleNextEnvironment()
  })

  visibilityObserver.observe(environmentHeadline)
  document.addEventListener('visibilitychange', scheduleNextEnvironment)
  reducedMotion.addEventListener('change', scheduleNextEnvironment)
  scheduleNextEnvironment()
}

const proofVideo = document.querySelector('.proof-video')
const videoToggle = document.querySelector('[data-video-toggle]')

if (proofVideo) {
  // A press wins over the preference until the preference itself changes.
  let choice = null

  const shouldPlay = () => choice ? choice === 'play' : !reducedMotion.matches

  const syncVideo = () => {
    if (shouldPlay()) {
      proofVideo.play().catch(() => {})
    } else {
      proofVideo.removeAttribute('autoplay')
      proofVideo.pause()
    }
  }

  const syncToggle = () => {
    if (!videoToggle) return
    const label = proofVideo.paused ? 'Play video' : 'Pause video'
    videoToggle.dataset.state = proofVideo.paused ? 'paused' : 'playing'
    videoToggle.setAttribute('aria-label', label)
    videoToggle.title = label
  }

  videoToggle?.addEventListener('click', () => {
    choice = proofVideo.paused ? 'play' : 'pause'
    syncVideo()
  })
  proofVideo.addEventListener('play', syncToggle)
  proofVideo.addEventListener('pause', syncToggle)
  reducedMotion.addEventListener('change', () => {
    choice = null
    syncVideo()
  })

  syncVideo()
  syncToggle()
}

// The splits illustration (Views::Pages::Workroom#splits). The page renders it finished; here,
// unless the reader has asked for less motion, it goes live: the stage holds under the header
// while the reader scrolls, the window grows a little as it arrives, and the workrooms and
// their splits build up one step at a time (and unbuild on the way back), the step list beside
// it marking where it is. Steps come from the page (SPLIT_STEPS), so the copy stays with the
// view.
const splits = document.querySelector('[data-splits]')

if (splits && !reducedMotion.matches) {
  const steps = JSON.parse(splits.dataset.splits)
  const stage = splits.querySelector('.splits-stage')
  const win = splits.querySelector('.splits-window')
  const layout = splits.querySelector('.splits-layout')
  const copy = splits.querySelector('.splits-copy')
  const progressLine = splits.querySelector('.splits-progress')
  const stepItems = [...splits.querySelectorAll('.splits-step')]
  const slots = [...splits.querySelectorAll('[data-slot]')]
  const panes = [...splits.querySelectorAll('[data-pane]')]
  const header = document.querySelector('.site-header')
  const easeOut = (t) => 1 - (1 - t) ** 3
  const isStacked = () => getComputedStyle(layout).gridTemplateColumns.split(' ').length === 1
  let shown = -1
  // The window's full size, measured with the tuck on load and resize; scrolling never changes it.
  let size

  const showStep = (step) => {
    if (step === shown) return
    shown = step
    const on = new Set(steps.slice(0, step + 1).flatMap((s) => s.on))
    slots.forEach((slot) => slot.classList.toggle('is-on', on.has(slot.dataset.slot)))
    panes.forEach((pane) => pane.classList.toggle('is-focus', pane.dataset.pane === steps[step].focus))
    stepItems.forEach((item, index) => {
      item.classList.toggle('is-current', index === step)
      item.classList.toggle('is-done', index < step)
    })
    progressLine.textContent = `Step ${step + 1} of ${steps.length}`
  }

  // The size the window grows to: the room beside the copy (below it on a phone), at most
  // 85% of the height under the header, so it keeps some space around it; taller than wide on
  // a phone, where a 16:10 window would be a thin strip.
  const targetSize = () => {
    const stacked = isStacked()
    const gap = parseFloat(getComputedStyle(layout).columnGap) || 0
    const across = stacked ? layout.clientWidth : layout.clientWidth - copy.offsetWidth - gap
    const tall = stacked ? stage.clientHeight - copy.offsetHeight - gap : stage.clientHeight
    const room = tall * 0.85
    const width = Math.min(across, stacked ? across : room * 1.6)
    const height = stacked ? Math.min(room, width * 1.15) : width / 1.6
    return { width, height }
  }

  // Pull the track in by the empty space above and below the splits at their full size, so they
  // arrive right under the row before instead of half a screen below it, and what follows (the
  // end of the band) comes straight after them. Measured on load and resize only: changing it
  // while scrolling would move the page under the reader.
  // Stacked on a phone, the copy sits above the window, so their heights add up.
  const tuck = () => {
    const stacked = isStacked()
    const gap = parseFloat(getComputedStyle(layout).rowGap) || 0
    size = targetSize()
    const full = stacked
      ? copy.offsetHeight + gap + size.height
      : Math.max(copy.offsetHeight, size.height)
    const keep = parseFloat(getComputedStyle(document.documentElement).fontSize) * 1.5
    const space = Math.max(0, (stage.clientHeight - full) / 2 - keep)
    splits.style.marginTop = `${-space}px`
    splits.style.marginBottom = `${-space}px`
  }

  const update = () => {
    // Every read comes before the writes, so a frame never forces a second layout.
    const rect = splits.getBoundingClientRect()
    const top = header?.offsetHeight ?? 0
    const travel = rect.height - stage.offsetHeight

    // Growing: from entering the viewport to reaching the header.
    // From 80% of its size to all of it, so the growth is felt without leaving a gap.
    const grow = 0.8 + 0.2 * easeOut(clamp((window.innerHeight - rect.top) / (window.innerHeight - top)))
    win.style.width = `${size.width * grow}px`
    win.style.height = `${size.height * grow}px`

    // Splitting: across the time the stage is held under the header.
    const progress = clamp((top - rect.top) / travel)
    showStep(Math.min(steps.length - 1, Math.floor(progress * steps.length)))
  }

  splits.classList.add('is-live')
  showStep(0)
  tuck()
  onScrollFrame(update, tuck)
}

// "A fresh copy for every task": the project's workrooms play out as the reader scrolls the
// card up the screen, and back as they scroll down. From the card's top reaching the middle of
// the screen to it nearing the top, the rows arrive one after another, the "New workroom" row
// lights up, and a new workroom appears and takes the yellow. The page renders the finished
// list; under reduced motion (or without JavaScript) that is all there is.
const workroomsMock = document.querySelector('[data-workrooms-mock]')

if (workroomsMock && !reducedMotion.matches) {
  const added = workroomsMock.querySelector('.wm-added')
  const newRow = workroomsMock.querySelector('.wm-new')
  const before = workroomsMock.querySelector(`[data-name="${workroomsMock.dataset.focusBefore}"]`)
  const arriving = [...workroomsMock.querySelectorAll('.wm-row:not(.wm-root)')]
    .filter((row) => row !== added)
  const ADD_AT = 0.85
  let last

  // Hold the finished size, so nothing below moves as rows come and go.
  workroomsMock.style.minHeight = `${workroomsMock.offsetHeight}px`
  workroomsMock.classList.add('is-scrubbing')

  const update = () => {
    const progress = scrollProgress(workroomsMock, 0.5, 0.15)
    if (progress === last) return
    last = progress

    // Each arriving row fades and rises over its own slice of the scroll, one after another.
    // They start faint rather than gone, so the card never reads as empty while it waits.
    arriving.forEach((row, index) => {
      const local = clamp((progress - index * 0.12) / 0.18)
      row.style.opacity = 0.35 + 0.65 * local
      row.style.transform = `translateY(${(1 - local) * 8}px)`
    })

    newRow.classList.toggle('is-lit', progress >= 0.7 && progress < ADD_AT)

    const isAdded = progress >= ADD_AT
    added.classList.toggle('is-hidden', !isAdded)
    added.classList.toggle('is-focus', isAdded)
    before?.classList.toggle('is-focus', !isAdded)
  }

  onScrollFrame(update)
}

// "See how much agent time you have left": time runs forward as the reader scrolls the card up
// the screen, from its top at the middle to 30% down (finishing sooner than the workrooms, so
// a reader passing at a normal pace sees the deficit that makes the point), and back as they
// scroll down. Usage
// climbs, the time to reset counts down, and each pace marker follows the share of its window
// gone, so the session overtakes its pace and turns to a deficit. The page renders the end;
// under reduced motion (or without JavaScript) that is all there is.
const usageMock = document.querySelector('[data-usage-mock]')

if (usageMock && !reducedMotion.matches) {
  const meters = JSON.parse(usageMock.dataset.usageMock)
  const lerp = ([from, to], t) => from + (to - from) * t
  let last

  // Mirrors Views::Pages::Workroom#usage_duration.
  const duration = (minutes) => {
    if (minutes >= 1440) return `${Math.floor(minutes / 1440)}d ${Math.floor((minutes % 1440) / 60)}h`
    if (minutes >= 60) return `${Math.floor(minutes / 60)}h${minutes % 60 ? ` ${minutes % 60}m` : ''}`
    return `${minutes}m`
  }

  const parts = meters.map((meter) => {
    const el = usageMock.querySelector(`.um-meter[data-meter="${meter.key}"]`)
    return {
      meter,
      el,
      used: el.querySelector('.um-used'),
      reset: el.querySelector('.um-reset'),
      fill: el.querySelector('.um-fill'),
      pace: el.querySelector('.um-pace'),
      delta: el.querySelector('.um-delta'),
      outlook: el.querySelector('.um-outlook'),
      footUsed: usageMock.querySelector(`.um-foot-used[data-meter="${meter.key}"]`),
      footDelta: usageMock.querySelector(`.um-foot-delta[data-meter="${meter.key}"]`)
    }
  })

  const update = () => {
    const t = scrollProgress(usageMock, 0.5, 0.3)
    if (t === last) return
    last = t

    parts.forEach((part) => {
      const { meter } = part
      const used = Math.round(lerp(meter.used, t))
      const reset = Math.round(lerp(meter.reset, t))
      const pace = Math.round(((meter.window - reset) * 100) / meter.window)
      const deficit = used > pace
      const delta = Math.abs(used - pace)

      part.el.dataset.state = deficit ? 'deficit' : 'reserve'
      part.used.textContent = used
      part.reset.textContent = `Resets in ${duration(reset)}`
      part.fill.setAttribute('width', used)
      part.pace.setAttribute('x', pace - 0.6)
      part.delta.textContent = `${delta}% in ${deficit ? 'deficit' : 'reserve'}`
      part.outlook.textContent = deficit ? 'May run out before reset' : 'Lasts until reset'
      if (part.footUsed) part.footUsed.textContent = `${used}%`
      if (part.footDelta) part.footDelta.textContent = deficit ? ` (+${delta}%)` : ''
    })
  }

  onScrollFrame(update)
}
