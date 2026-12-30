;;; lisp/agent-shell-notify.el -*- lexical-binding: t; -*-
;;
;; Announce agent shells that are waiting for input.
;;
;; Switching focus from an agent-shell may mean missing that user input is required.
;; agent-shell emits an `idle' event `agent-shell-idle-timeout'
;; seconds after a turn completes or a permission prompt appears, and cancels it
;; again on `input-submitted' / `permission-response' / `tool-call-update'.
;;
;; There are two notification channels:
;; - a desktop notification
;; - a `⏳N' counter in `global-mode-string'
;;
;; Enable with `(+agent-shell-notify-mode +1)'; see config.el, which also sets
;; `agent-shell-idle-timeout'.

;;; Code:

(require 'map)

;; Defined by `define-minor-mode' at the bottom, but read by
;; `+agent-shell-notify--on-idle' above it.
(defvar +agent-shell-notify-mode)

(defvar +agent-shell-notify-desktop t
  "Non-nil to raise a desktop notification for an unattended waiting shell.")

(defvar +agent-shell-notify--waiting nil
  "Agent shell buffers waiting for input, longest-waiting first.")

(defvar-local +agent-shell-notify--id nil
  "D-Bus id of this buffer's outstanding notification, so it can be replaced.")


;;; Where a shell is, and whether you're looking at it

(defun +agent-shell-notify--attended-p (buffer)
  "Non-nil when BUFFER is on screen in a frame that has input focus.
`frame-focus-state' answers `unknown' on some window systems; treat that
as attended rather than nagging about a shell that may be in plain sight."
  (when-let* ((win (get-buffer-window buffer 'visible)))
    (not (null (frame-focus-state (window-frame win))))))

(defun +agent-shell-notify--workspace (buffer)
  "Name of a workspace holding BUFFER, preferring the current one.
Preferring the current one keeps `+agent-shell-notify-next' from dragging
you elsewhere for a shell that is already right here."
  (when (and (bound-and-true-p persp-mode)
             (fboundp '+workspace-contains-buffer-p))
    (if (+workspace-contains-buffer-p buffer)
        (+workspace-current-name)
      (seq-find (lambda (name)
                  (when-let* ((ws (+workspace-get name t)))
                    (+workspace-contains-buffer-p buffer ws)))
                (+workspace-list-names)))))


;;; The waiting list

(defun +agent-shell-notify--forget (buffer)
  "Drop BUFFER from the waiting list and withdraw its notification."
  (when (memq buffer +agent-shell-notify--waiting)
    (setq +agent-shell-notify--waiting
          (delq buffer +agent-shell-notify--waiting))
    (when (buffer-live-p buffer)
      (when-let* ((id (buffer-local-value '+agent-shell-notify--id buffer)))
        (ignore-errors (notifications-close-notification id)))
      (with-current-buffer buffer (setq +agent-shell-notify--id nil)))
    (force-mode-line-update t)))

(defun +agent-shell-notify--prune (&rest _)
  "Forget waiting buffers that are dead or now being looked at.
Runs from `window-buffer-change-functions' and friends, so it has to stay
cheap when nothing is waiting."
  (dolist (buffer (copy-sequence +agent-shell-notify--waiting))
    (when (or (not (buffer-live-p buffer))
              (+agent-shell-notify--attended-p buffer))
      (+agent-shell-notify--forget buffer))))


;;; Going to a waiting shell

(defun +agent-shell-notify--visit (buffer)
  "Switch to BUFFER, following it into its own workspace if need be."
  (when (buffer-live-p buffer)
    (let ((ws (+agent-shell-notify--workspace buffer)))
      (when (and ws (not (equal ws (+workspace-current-name))))
        (+workspace-switch ws)))
    ;; A workspace switch restores a window configuration, so only look for an
    ;; existing window once that has happened.
    (if-let* ((win (get-buffer-window buffer 0)))
        (select-window win)
      (pop-to-buffer buffer '((display-buffer-reuse-window
                               display-buffer-same-window))))
    (select-frame-set-input-focus (selected-frame))
    (+agent-shell-notify--forget buffer)))

;;;###autoload
(defun +agent-shell-notify-next ()
  "Visit the agent shell that has been waiting longest for input.
Visiting clears it, so repeating the command walks the whole queue."
  (interactive)
  (+agent-shell-notify--prune)
  (if-let* ((buffer (car +agent-shell-notify--waiting)))
      (+agent-shell-notify--visit buffer)
    (message "No agent shell waiting for input")))


;;; Channel 1: desktop notification

(defun +agent-shell-notify--announce (buffer reason)
  "Raise a desktop notification about BUFFER, explaining REASON."
  (when +agent-shell-notify-desktop
    (require 'notifications)
    (let* ((ws (+agent-shell-notify--workspace buffer))
           (id (ignore-errors
                 (notifications-notify
                  :title (format "%s is waiting" (buffer-name buffer))
                  :body (if ws (format "%s — workspace %s" reason ws) reason)
                  :app-name "Emacs"
                  :category "im.received"
                  :replaces-id (or (buffer-local-value '+agent-shell-notify--id
                                                       buffer)
                                   0)
                  :actions '("default" "Show")
                  :on-action (lambda (&rest _)
                               (+agent-shell-notify--visit buffer))))))
      (with-current-buffer buffer (setq +agent-shell-notify--id id)))))


;;; Channel 2: mode-line counter

(defun +agent-shell-notify--mode-line-string ()
  "Mode-line segment counting the agent shells that want input."
  (when +agent-shell-notify--waiting
    (propertize
     (format " ⏳%d" (length +agent-shell-notify--waiting))
     'face 'warning
     'help-echo (concat "Agent shells waiting for input:\n"
                        (mapconcat
                         (lambda (b)
                           (format "  %s%s" (buffer-name b)
                                   (if-let* ((ws (+agent-shell-notify--workspace b)))
                                       (format " [%s]" ws) "")))
                         +agent-shell-notify--waiting "\n")
                        "\nmouse-1: visit the longest-waiting")
     'mouse-face 'mode-line-highlight
     'local-map (let ((map (make-sparse-keymap)))
                  (define-key map [mode-line mouse-1] #'+agent-shell-notify-next)
                  map))))

(defvar +agent-shell-notify-mode-line-construct
  '(:eval (+agent-shell-notify--mode-line-string))
  "`global-mode-string' entry for the waiting-shell counter.")
(put '+agent-shell-notify-mode-line-construct 'risky-local-variable t)


;;; Event plumbing

(defun +agent-shell-notify--on-idle (buffer event)
  "Record BUFFER as waiting, given an agent-shell `idle' EVENT."
  (let* ((data (map-elt event :data))
         (idle-event (map-elt data :idle-event)))
    ;; Subscriptions outlive the mode, so re-check it here rather than trusting
    ;; that disabling the mode unhooked every shell that ever registered.
    (unless (or (not +agent-shell-notify-mode)
                (+agent-shell-notify--attended-p buffer)
                ;; A turn the user interrupted isn't waiting on anything.
                (equal (map-elt data :stop-reason) "cancelled"))
      (unless (memq buffer +agent-shell-notify--waiting)
        (setq +agent-shell-notify--waiting
              (append +agent-shell-notify--waiting (list buffer)))
        (force-mode-line-update t))
      (+agent-shell-notify--announce
       buffer (if (eq idle-event 'permission-request)
                  "Needs permission"
                "Finished — waiting for input")))))

(defun +agent-shell-notify-register-h ()
  "Subscribe this agent shell to the events the waiting list needs.
Safe to call from `agent-shell-mode-hook', which agent-shell runs once the
buffer-local state is ready (see its docstring)."
  (let ((buffer (current-buffer)))
    (agent-shell-subscribe-to
     :shell-buffer buffer :event 'idle
     :on-event (lambda (event) (+agent-shell-notify--on-idle buffer event)))
    (dolist (event '(input-submitted permission-response clean-up))
      (agent-shell-subscribe-to
       :shell-buffer buffer :event event
       :on-event (lambda (_) (+agent-shell-notify--forget buffer))))))


;;; Entry point

;;;###autoload
(define-minor-mode +agent-shell-notify-mode
  "Announce agent shells that are waiting for input.

Shells created while this mode is on subscribe to agent-shell's `idle'
event; see `agent-shell-idle-timeout' for how long a shell must sit
unanswered before it counts as waiting."
  :global t
  :group 'agent-shell
  (cond
   (+agent-shell-notify-mode
    (add-hook 'agent-shell-mode-hook #'+agent-shell-notify-register-h)
    (add-hook 'window-buffer-change-functions #'+agent-shell-notify--prune)
    (add-hook 'window-selection-change-functions #'+agent-shell-notify--prune)
    ;; `add-function' doesn't dedupe and this body re-runs on every enable.
    (remove-function after-focus-change-function #'+agent-shell-notify--prune)
    (add-function :after after-focus-change-function #'+agent-shell-notify--prune)
    (add-to-list 'global-mode-string
                 '+agent-shell-notify-mode-line-construct 'append))
   (t
    (remove-hook 'agent-shell-mode-hook #'+agent-shell-notify-register-h)
    (remove-hook 'window-buffer-change-functions #'+agent-shell-notify--prune)
    (remove-hook 'window-selection-change-functions #'+agent-shell-notify--prune)
    (remove-function after-focus-change-function #'+agent-shell-notify--prune)
    (setq global-mode-string
          (delq '+agent-shell-notify-mode-line-construct global-mode-string))
    (mapc #'+agent-shell-notify--forget
          (copy-sequence +agent-shell-notify--waiting)))))

(provide 'agent-shell-notify)
;;; agent-shell-notify.el ends here
