# xutil.el - A personal suite of useful Emacs functions

## Installation

```elisp
(use-package xutil
  :vc (:url "https://github.com/xplutoy/xutil.el"
       :rev :newest))
```

## Main functions

### Highlighting

| Command | Description |
|---------|-------------|
| `M-x xutil-toggle-highlight-at-point` | Toggle highlighting of the symbol at point (or active region). A lightweight alternative to *highlight-symbol*. |
| `M-x xutil-hl-todo-mode` | Global minor mode that highlights codetags (`TODO`, `FIXME`, `BUG`, `NOTE`, …) via font-lock — an alternative to the *hl-todo* package. |

Highlight codetags are configured through `xutil-hl-todo-keywords`, an alist of
`("TAG" . face)`:

```elisp
(xutil-hl-todo-mode 1)
```

### Text manipulation

| Command | Description |
|---------|-------------|
| `M-x xutil-move-region-up` | Move the active region up by N lines (prefix arg sets N). Keeps the region selected. |
| `M-x xutil-move-region-down` | Move the active region down by N lines. |
| `M-x xutil-top-join-line` | Join the current line with the line beneath it. |
| `M-x xutil-comment-dwim` | Comment N lines (default current); comments the active region when present. |
| `M-x xutil-delete-this-file` | Delete the file visited by the current buffer and kill the buffer (with confirmation). |

Set `xutil-move-region-skip-invisible` to non-nil (default `t`) to skip
invisible lines when moving a region.

### Search & replace

| Command | Description |
|---------|-------------|
| `M-x xutil-replace-symbol-at-point` | Replace all occurrences of the symbol at point (or the active region) with a prompted string. A prefix arg inserts the replacement verbatim (disables case preservation). |
| `M-x xutil-github-search` | Search GitHub for the symbol at point, the region, or a prompted query, via your default browser. |

`xutil-replace-ignore-narrowing` (non-nil) makes replacement run across the
entire file, ignoring any narrowing.

### Window & narrowing

| Command | Description |
|---------|-------------|
| `M-x xutil-quick-window-jump` | One window → split it; two windows → jump to the other; more → label each window with a character (`j k l ; a s d f`) and jump to the one you type. |
| `M-x xutil-narrow-or-widen-dwim` | Widen if narrowed; otherwise narrow to the region, an Org block/subtree, or the current defun. |
| `M-x xutil-keyboard-quit` | DWIM quit: clears the region, the completion window, or the minibuffer, falling back to `keyboard-quit`. |

### Network proxy

| Command | Description |
|---------|-------------|
| `M-x xutil-http-proxy-mode` | Global minor mode toggling the local HTTP proxy for Emacs and subprocesses (git, curl, …). Default `127.0.0.1:7890`, set via `xutil-http-proxy-host` / `xutil-http-proxy-port`. |

## References

- [`wizard.el`](https://github.com/jamescherti/wizard.el) — James Cherti's original project, of which `xutil.el` is a trimmed derivative.
- [`crux.el`](https://github.com/bbatsov/crux)
- [`karthink/.emacs.d](https://github.com/karthink/.emacs.d/)
