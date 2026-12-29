const terminalContainer = document.getElementById("terminal");
const terminal = new Terminal({
  fontFamily: '"Ubuntu Mono", monospace', fontSize: 17, scrollback: 5000,
  cursorBlink: true, allowProposedApi: true, theme: { background: "#18181b", foreground: "#f4f4f5" }
});
const fit = new FitAddon.FitAddon();
const host = chrome.webview;
let binding = 0;
const send = (type, data = {}) => host.postMessage({ type, binding, ...data });
terminal.loadAddon(fit);
terminal.open(terminalContainer);
terminal.parser.registerOscHandler(52, () => true);
terminal.onData(text => {
  for (let offset = 0; offset < text.length;) {
    let end = Math.min(offset + 4096, text.length);
    if (end < text.length && /[\uD800-\uDBFF]/.test(text[end - 1])) end--;
    send("input", { text: text.slice(offset, end) });
    offset = end;
  }
});
terminal.onBinary(text => send("binary", { text: btoa(text) }));
terminal.onResize(({ cols, rows }) => send("resize", { cols, rows }));
terminal.attachCustomKeyEventHandler(event => {
  const key = event.key.toLowerCase();
  if (event.type !== "keydown") return true;
  if ((event.ctrlKey && event.shiftKey && key === "c") || (event.ctrlKey && key === "insert")) {
    if (terminal.hasSelection()) send("copy", { text: terminal.getSelection() });
    return false;
  }
  if ((event.ctrlKey && event.shiftKey && key === "v") || (event.shiftKey && key === "insert")) {
    send("paste");
    return false;
  }
  return true;
});
host.addEventListener("message", ({ data }) => {
  if (data.type === "output") {
    const bytes = Uint8Array.from(atob(data.text), value => value.charCodeAt(0));
    terminal.write(bytes, () => send("rendered", { sequence: data.sequence }));
  } else if (data.type === "paste") {
    terminal.paste(data.text);
  } else if (data.type === "localization") {
    document.documentElement.lang = data.language;
    document.title = data.title;
    terminalContainer.setAttribute("aria-label", data.label);
  } else if (data.type === "open") {
    binding = data.binding;
    terminal.reset();
    terminal.clear();
    terminal.options.disableStdin = false;
    fit.fit();
    terminal.focus();
    send("resize", { cols: terminal.cols, rows: terminal.rows });
  } else if (data.type === "clear") {
    terminal.clear();
    terminal.focus();
  } else if (data.type === "copy") {
    if (terminal.hasSelection()) send("copy", { text: terminal.getSelection() });
    terminal.focus();
  } else if (data.type === "font") {
    terminal.options.fontSize = data.size;
    fit.fit();
    terminal.focus();
  } else if (data.type === "stop") {
    binding = 0;
    terminal.reset();
    terminal.clear();
    terminal.options.disableStdin = true;
  }
});
new ResizeObserver(() => fit.fit()).observe(terminalContainer);
document.fonts.ready.then(() => { fit.fit(); terminal.focus(); send("ready"); });
