(() => {
    if (window !== top || location.origin !== 'https://feedback.osmium.org.cn') return false
    const root = document.documentElement
    const page = document.scrollingElement
    if (!page || !document.body || matchMedia('(forced-colors: active)').matches) return false
    if (!getComputedStyle(root).getPropertyValue('--scroll-thumb').trim()) return false
    if (document.getElementById('osmium-page-scrollbar')) return true

    const rail = document.createElement('div')
    const thumb = document.createElement('div')
    rail.id = 'osmium-page-scrollbar'
    rail.setAttribute('aria-hidden', 'true')
    Object.assign(rail.style, {
        position: 'fixed', top: '0', right: '0', bottom: '0', zIndex: '1000',
        pointerEvents: 'none', borderRadius: '999px', backgroundColor: 'var(--scroll-rail)',
        contain: 'strict', display: 'none'
    })
    Object.assign(thumb.style, {
        borderRadius: 'inherit', boxSizing: 'border-box', borderStyle: 'solid',
        borderColor: 'transparent', backgroundClip: 'padding-box',
        backgroundColor: 'var(--scroll-thumb)', willChange: 'transform'
    })
    rail.append(thumb)
    document.body.append(rail)

    let viewport = 0
    let content = 0
    let travel = 0
    let frame = 0
    const pixels = (value, max, fallback) => {
        const size = parseFloat(value)
        return size > 0 && size <= max ? size : fallback
    }
    const paint = () => {
        frame = 0
        const height = root.clientHeight
        const total = page.scrollHeight
        const offset = page.scrollTop
        if (height !== viewport || total !== content) {
            viewport = height
            content = total
            const gutter = innerWidth - root.clientWidth
            const visible = height > 0 && total > height && !(gutter > 1 && gutter <= 24)
            travel = 0
            if (!visible) {
                rail.style.display = 'none'
                return
            }
            const coarse = matchMedia('(pointer: coarse)').matches
            const track = getComputedStyle(root, '::-webkit-scrollbar')
            const handle = getComputedStyle(root, '::-webkit-scrollbar-thumb')
            const width = pixels(track.width, 24, coarse ? 7 : 11)
            const inset = Math.min((width - 1) / 2, pixels(handle.borderRightWidth, 8, coarse ? 2 : 3))
            const minimum = pixels(handle.minHeight, 96, 42)
            const length = Math.min(height, Math.max(minimum, height * height / total))
            rail.style.display = 'block'
            rail.style.width = width + 'px'
            thumb.style.borderWidth = inset + 'px'
            thumb.style.height = length + 'px'
            travel = height - length
        }
        if (!travel) return
        const position = Math.max(0, Math.min(1, offset / (total - height)))
        thumb.style.transform = 'translateY(' + position * travel + 'px)'
    }
    const schedule = () => {
        if (!frame) frame = requestAnimationFrame(paint)
    }
    window.addEventListener('scroll', schedule, { passive: true })
    const resize = () => {
        viewport = 0
        schedule()
    }
    window.addEventListener('resize', resize)
    window.addEventListener('pageshow', resize)
    if (typeof ResizeObserver === 'function') {
        const observer = new ResizeObserver(schedule)
        observer.observe(document.body)
        observer.observe(root)
    } else {
        document.addEventListener('load', schedule, true)
    }
    paint()
    return true
})()
