;;; $DOOMDIR/config.el -*- lexical-binding: t; -*-

;; Place your private configuration here! Remember, you do not need to run 'doom
;; sync' after modifying this file!


;; Some functionality uses this to identify you, e.g. GPG configuration, email
;; clients, file templates and snippets.
;; (setq no-native-compile t)

(setq user-full-name "Joel McCracken"
      user-mail-address "mccraken.joel@gmail.com")

(setq haskell-stylish-on-save t)

;; Doom exposes five (optional) variables for controlling fonts in Doom. Here
;; are the three important ones:
;;
;; + `doom-font'
;; + `doom-variable-pitch-font'
;; + `doom-big-font' -- used for `doom-big-font-mode'; use this for
;;   presentations or streaming.
;;
;; They all accept either a font-spec, font string ("Input Mono-12"), or xlfd
;; font string. You generally only need these two:
;; (setq doom-font (font-spec :family "monospace" :size 12 :weight 'semi-light)
;;       doom-variable-pitch-font (font-spec :family "sans" :size 13))

;; There are two ways to load a theme. Both assume the theme is installed and
;; available. You can either set `doom-theme' or manually load a theme with the
;; `load-theme' function. This is the default:
(setq doom-theme 'doom-one)

;; This determines the style of line numbers in effect. If set to `nil', line
;; numbers are disabled. For relative line numbers, set this to `relative'.
;; (setq display-line-numbers-type t)

;; If you use `org' and don't want your org files in the default location below,
;; change `org-directory'. It must be set before org loads!
;; (setq org-directory "~/freckle/notes/")

(defun jnm/workstation-name ()
  "This machine's workstation name, or nil if none.

Read from the state file `fun' maintains -- see
`workstationNameStateFile' in funstation's Funstation.hs.

nil means `fun' has not bootstrapped this machine yet.
Deliberately NOT the OS hostname."
  (let ((file "~/.local/state/funstation/workstationName"))
    (when (file-readable-p file)
      (let ((name (string-trim (with-temp-buffer
                                 (insert-file-contents file)
                                 (buffer-string)))))
        (unless (string-empty-p name) name)))))

(defun jnm/org-common-config (dir)
  (setq org-directory (file-name-as-directory dir))
  (setq org-roam-directory (concat org-directory "zettel/"))

  (setq org-roam-db-location
        (concat org-directory
                "org-roam." (or (jnm/workstation-name) "default") ".db"))
  (setq org-id-locations-file (concat org-directory ".orgids.el"))
  (setq org-agenda-files
        (mapcar (lambda (f) (concat org-directory f))
                (list "actions.org" "projects.org")))
  (setq +org-capture-notes-file "inbox.org"))

(use-package! daml-mode
  :mode "\\.daml\\'"
  :commands (daml-mode))

;; Tell me when an agent shell I'm not looking at is waiting for input.
;; Only adds hooks, so it's safe to turn on before agent-shell itself loads.
(load! "lisp/agent-shell-notify")
(+agent-shell-notify-mode +1)

;; `M-x agent-shell-anthropic-start-claude-code' to begin.
(use-package! agent-shell
  :defer t
  :init
  ;; Doom only files buffers into a perspective from `doom-switch-buffer-hook',
  ;; which runs off `window-buffer-change-functions' — too early for an agent
  ;; shell (not yet in `agent-shell-mode', so `doom-unreal-buffer-p' rejects it)
  ;; and with the wrong buffer current when the shell opens in another window.
  ;; Merely selecting that window later never re-fires it, so the buffer stays
  ;; invisible to `+vertico/switch-workspace-buffer'. Register it by hand.
  (add-hook! 'agent-shell-mode-hook
    (defun +agent-shell-register-buffer-h ()
      (doom-mark-buffer-as-real-h)
      (when (bound-and-true-p persp-mode)
        (persp-add-buffer (current-buffer) (get-current-persp) nil nil))))
  :custom
  ;; `M-x agent-shell' goes straight to Claude Code, no agent picker.
  (agent-shell-preferred-agent-config 'claude-code)
  ;; make header less annoyingly large
  (agent-shell-header-style 'text)
  :config
  ;; How long a shell sits unanswered before `lisp/agent-shell-notify' counts
  ;; it as waiting. NB. an alist gives per-event timeouts, e.g.:
  ;;   (setq agent-shell-idle-timeout '((permission-request . 0)
  ;;                                    (turn-complete . 15)))
  (setq agent-shell-idle-timeout 1))

;; Load this machine's host config.  No workstation name means none is loaded
(let* ((ws-name (jnm/workstation-name))
       (ws-cfg (and ws-name
                    (concat (or (getenv "WS_CONFIG") "~/.config/funstation")
                            "/hosts/"
                            ws-name
                            "/config.el"))))
  (if (and ws-cfg (file-exists-p ws-cfg))
      (progn
        (message "funstation: loading host config %s" ws-cfg)
        (load ws-cfg))
    (message "funstation: no host config loaded (workstation: %s)"
             (or ws-name "none resolved"))))

(defun jnm/ef-ssh-belthronding ()
  "open EF via ssh on belthronding"
  (interactive)
  ;; (find-file "/ssh:joel@belthronding.wildkraken.monster:~/EF/")
  (find-file "/ssh:joel@137.184.110.5:~/EF/"))

(defun jnm/org-ts ()
  "make sure org is loaded, call org-timestamp-inactive"
  (interactive)
  (require 'org)
  (call-interactively #'org-timestamp-inactive))

(map! :leader (:prefix-map ("SPC" . "custom keybinds")
                           "e" #'jnm/ef-ssh-belthronding
                           "d" #'jnm/org-ts
                           "a" #'+agent-shell-notify-next
                           ))

(after! +popup
  ;; added here to change the behavior of *info* buffers (set :quit to nil)
  (set-popup-rules!
    '(("^\\*Completions" :ignore t)
      ("^\\*Local variables\\*$"
       :vslot -1 :slot 1 :size +popup-shrink-to-fit)
      ("^\\*\\(?:[Cc]ompil\\(?:ation\\|e-Log\\)\\|Messages\\)"
       :vslot -2 :size 0.3  :autosave t :quit t :ttl nil)
      ("^\\*\\(?:doom \\|Pp E\\)"  ; transient buffers (no interaction required)
       :vslot -3 :size +popup-shrink-to-fit :autosave t :select ignore :quit t :ttl 0)
      ("^\\*doom:"  ; editing buffers (interaction required)
       :vslot -4 :size 0.35 :autosave t :select t :modeline t :quit nil :ttl t)
      ("^\\*doom:\\(?:v?term\\|e?shell\\)-popup"  ; editing buffers (interaction required)
       :vslot -5 :size 0.35 :select t :modeline nil :quit nil :ttl nil)
      ("^\\*\\(?:Wo\\)?Man "
       :vslot -6 :size 0.45 :select t :quit t :ttl 0)
      ("^\\*Calc"
       :vslot -7 :side bottom :size 0.4 :select t :quit nil :ttl 0)
      ("^\\*Customize"
       :slot 2 :side right :size 0.5 :select t :quit nil)
      ("^ \\*undo-tree\\*"
       :slot 2 :side left :size 20 :select t :quit t)
      ;; `help-mode', `helpful-mode'
      ("^\\*\\([Hh]elp\\|Apropos\\)"
       :slot 2 :vslot -8 :size 0.42 :select t)
      ("^\\*eww\\*"  ; `eww' (and used by dash docsets)
       :vslot -11 :size 0.35 :select t)
      ("^\\*xwidget"
       :vslot -11 :size 0.35 :select nil)
      ("^\\*info\\*$"  ; `Info-mode'
       :slot 2 :vslot 2 :size 0.45 :select t :quit nil))
    '(("^\\*Warnings" :vslot 99 :size 0.25)
      ("^\\*Backtrace" :vslot 99 :size 0.4 :quit nil)
      ("^\\*CPU-Profiler-Report "    :side bottom :vslot 100 :slot 1 :height 0.4 :width 0.5 :quit nil)
      ("^\\*Memory-Profiler-Report " :side bottom :vslot 100 :slot 2 :height 0.4 :width 0.5 :quit nil)
      ("^\\*Process List\\*" :side bottom :vslot 101 :size 0.25 :select t :quit t)
      ("^\\*\\(?:Proced\\|timer-list\\|Abbrevs\\|Output\\|Occur\\|unsent mail.*?\\|message\\)\\*" :ignore t))))

(after! org
  (setq org-agenda-custom-commands
      '(("p" "Projects" tags "+CATEGORY=\"PROJ\"+LEVEL=1")
        ("a" "Actions" tags "+TODO=\"TODO\"|+TODO=\"LOOP\"")))

  (setq +org-capture-notes-file "inbox.org")

  (add-hook 'org-mode-hook 'turn-on-auto-fill)

  (setq org-src-preserve-indentation t)
  (setq org-adapt-indentation t)
  (setq org-startup-indented t)

  ;; set indentation for src blocks
  ;; this does all the cases I care about.
  ;; i'm not sure what downsides of this config setup might be.
  ;; TODO it might be worth writing a blog post/tech note about this topic
  ;; examine the various cases and what I care about: indented src block cookies
  ;; below a simple list item, it will add spaces to the body of src block intelligently;
  ;; doesn't do it when using the default doom emacs insert/snippet code, but
  ;; easily fixable (the block cookies are indented as desired, but no
  ;; indentation for block content)
  (setq org-edit-src-content-indentation 2)
  (setq org-src-preserve-indentation nil))

;; (set-face-attribute 'default nil :family "Iosevka")
;; (set-face-attribute 'variable-pitch nil :family "Iosevka Aile")
;; (set-face-attribute 'org-modern-symbol nil :family "Iosevka")

(after! org-modern
  ;; recent as of [2025-04-28 Mon] changes to doom emacs config has +pretty
  ;; use org-modern, and the default font doesn't render
  (set-face-attribute 'org-modern-symbol nil :family "Iosevka Term"))

;; This determines the style of line numbers in effect. If set to `nil', line
;; numbers are disabled. For relative line numbers, set this to `relative'.
;; (setq display-line-numbers-type t)

(setq global-flycheck-mode nil)


;; (load-theme 'tsdh-light)
;;

(load-theme 'modus-operandi)
(modus-themes-load-theme 'modus-operandi)

;; (setq
;;  ;; Edit settings
;;  org-auto-align-tags nil
;;  org-tags-column 0
;;  org-fold-catch-invisible-edits 'show-and-error
;;  org-special-ctrl-a/e t
;;  org-insert-heading-respect-content t

;;  ;; Org styling, hide markup etc.
;;  org-hide-emphasis-markers t
;;  org-pretty-entities t
;;  org-agenda-tags-column 0
;;  org-ellipsis "…")

;; (global-org-modern-mode)


(setq org-ellipsis "…")

;; (modify-all-frames-parameters
;;  '((right-divider-width . 20)
;;    (internal-border-width . 20)))

(dolist (face '(window-divider
                window-divider-first-pixel
                window-divider-last-pixel))
  (face-spec-reset-face face)
  (set-face-foreground face (face-attribute 'default :background)))

(set-face-background 'fringe (face-attribute 'default :background))

(global-org-modern-mode)

;; (setq twelf-root "~/.local/share/twelf/")
;; (load (concat twelf-root "emacs/twelf-init.el"))


;; (add-to-list 'load-path "~/Projects/shen-elisp/")
;; (require 'shen-elisp)
;; (require 'shen-repl)
;; (setq org-src-preserve-indentation nil)

;; Here are some additional functions/macros that could help you configure Doom:
;;
;; - `load!' for loading external *.el files relative to this one
;; - `use-package!' for configuring packages
;; - `after!' for running code after a package has loaded
;; - `add-load-path!' for adding directories to the `load-path', relative to
;;   this file. Emacs searches the `load-path' when you load packages with
;;   `require' or `use-package'.
;; - `map!' for binding new keys
;;
;; To get information about any of these functions/macros, move the cursor over
;; the highlighted symbol at press 'K' (non-evil users must press 'C-c c k').
;; This will open documentation for it, including demos of how they are used.
;;
;; You can also try 'gd' (or 'C-c c d') to jump to their definition and see how
;; they are implemented.
;; emacsclient -c raises the frame but doesn't always take input focus under
;; Wayland/GNOME. Do it from the server hook
(add-hook 'server-after-make-frame-hook
          (lambda () (select-frame-set-input-focus (selected-frame))))

(setq safe-local-variable-values
      '((lsp-haskell-server-path . "~/bin/haskell-language-server-macOS-8.8.4")
        (lsp-haskell-formatting-provider . "stylish-haskell")
        (lsp-enable-file-watchers . t)
        (lsp-file-watch-threshold . 2000)
        (org-babel-noweb-wrap-start . "«")
        (org-babel-noweb-wrap-end . "»")
        (org-src-preserve-indentation)
        (eval progn
              (make-local-variable 'projectile-make-test-cmd)
              (setq projectile-ruby-test-cmd "rake"))
        (eval message "starting yaml-mode")
        (eval message "hello there")
        (eval progn
              (let*
                  ((load-path
                    (cons
                     (locate-dominating-file default-directory "ef.el")
                     load-path)))
                (require 'ef)))
        (jnm/in-ef-dir . t)
        (ef/files "actions.org" "projects-maintenance.org" "projects.org" "upcoming.org" "waiting.org")))

