;;; vloot.el --- Every repository, as onefetch describes it  -*- lexical-binding: t -*-

;; SPDX-License-Identifier: MIT
;; Copyright © Josep Bigorra <jjbigorra@gmail.com>

;; Author: Josep Bigorra <jjbigorra@gmail.com>
;; URL: https://github.com/jjba23/vloot.el
;; Version: 0.1.0
;; Keywords: tools, git, repositories, onefetch
;; Package-Requires: ((emacs "29.1"))

;;; Commentary:

;; `onefetch' is a program that says what a repository has become: the
;; languages it is written in and how much of each, the people who wrote it,
;; when it started, its last change, its commits, its lines of code, the files
;; that churn, its licence and the URL it came from -- beside a piece of ASCII
;; art for its main language, drawn in that language's own colour.  It
;; describes one directory at a time, from a terminal, and it is the thing one
;; opens to remember what a checkout has turned into.
;;
;; This package asks it about every repository of `vloot-directories' and puts
;; the answers in one buffer, a block per repository, in the order of their
;; names or of the last change.  The screen is a fleet view: what has been
;; worked on lately, what has gone quiet, which repositories are written in
;; what, and what each one is three hundred commits into.
;;
;; What is in a block is onefetch's own output, character for character,
;; escape codes and all.  That is the whole point of doing it this way: the
;; colours -- the magenta of an Emacs Lisp repository, the chips that are each
;; language's colour, the palette, the sparkline, the art -- are not imitated
;; here, they are the program's own, and `ansi-color' turns its escape codes
;; into faces on the text.  A reimplementation would be a different drawing of
;; the same idea, and it would be wrong the first time onefetch changed its
;; mind about a colour.
;;
;; What that costs is time.  onefetch reads a repository's whole history, so a
;; checkout with a million commits takes seconds where the others take a tenth
;; of one, and asking git which commit each checkout is at is a call per
;; repository.  So nothing of it happens in the window: the screen is drawn at
;; once, a process walks the directories and asks git as it goes -- one
;; process, not one per repository -- and the repositories are described as
;; the answers arrive, `vloot-parallelism' of them at a time.  What was
;; described in this session is remembered, so opening the screen again is
;; instant, and `g' asks again.
;;
;; The keys are the ones the screen is read with: `n' and `p' walk the
;; repositories, `TAB' folds the block point is in, `RET' opens it in Magit,
;; `o' in Dired, `b' in a browser, `s' changes the order, `f' shows only the
;; repositories whose name matches, and `m' is onefetch's own options -- the
;; art, the palette, how many authors, which fields to leave out.
;;
;; The fleet is not the only thing it draws.  `vloot-project' asks about one
;; repository -- the project of the buffer it is called in, a block of the
;; fleet's screen, or a checkout picked from a prompt -- and draws the same
;; block, with the same mode and the same keys, in a buffer named after it.
;; What the fleet's reading would have said of it is one git call here, so
;; there is nothing to walk; the description is the one the fleet keeps, by
;; directory, commit and arguments, so a repository described on either
;; screen is on the other at once.

;;; Code:

(require 'ansi-color)
;; `transient' is read for its macros when this file is compiled, and asked for
;; when the menu is opened rather than when the file is read: the menu is a
;; thing pressed at a screen, so a screen is also the latest moment it can be
;; needed.  The declarations are what its macro expands into.
(eval-when-compile (require 'transient))
(declare-function transient--set-layout "transient" (&rest args))
(declare-function transient-prefix "transient" (&rest args))
(declare-function transient-setup "transient" (&rest args))
(declare-function vloot-menu "vloot" (&rest args))
(declare-function magit-status "magit" (&optional directory))
(require 'cl-lib)
(require 'project)
(require 'seq)
(require 'subr-x)

(defconst vloot-version "0.1.0"
  "The version of this package.")

(defgroup vloot nil
  "Every repository of mine, as onefetch describes it."
  :group 'tools
  :prefix "vloot-")

;;;
;;; ====== The settings ======
;;;

(defcustom vloot-directories '("~/Hacking")
  "The directories whose repositories the screen shows.

Each one is read one level down, which is where checkouts live: a `.git'
found by walking a whole tree is a submodule's or a cache's.  A directory
that is not there is passed over, so a list of this machine's own places is
still a list on another machine."
  :type '(repeat directory)
  :group 'vloot)

(defcustom vloot-executable "onefetch"
  "The program that describes a repository."
  :type 'string
  :group 'vloot)

(defcustom vloot-arguments '("--true-color" "always")
  "The arguments every call to `vloot-executable' is given.

The one thing here that is not onefetch's own default is the colour.  Asked
for `auto', onefetch decides from the terminal it is writing to, and a
process whose output Emacs reads is not a terminal, so the chips would be
the eight palette colours in turn rather than each language's own.  Emacs
can show the true colours, and this asks for them.

Everything else onefetch offers on its command line is here as it is on the
command line -- `--number-of-authors', `--no-art', `--disabled-fields' and
the rest -- and `m' in the screen changes the ones worth changing while the
screen is looked at."
  :type '(repeat string)
  :group 'vloot)

(defcustom vloot-order 'name
  "The order the repositories are shown in: `name' or `recent'.

`recent' is by the date of the last commit, newest first, which is what
says what one has been working on; a repository with no commit yet has no
date and comes last.  `s' in the screen changes this."
  :type '(choice (const :tag "By name" name)
                 (const :tag "By last change, newest first" recent))
  :group 'vloot)

(defcustom vloot-parallelism 4
  "How many repositories are described at once.

onefetch reads a repository's whole history and counts its lines, so the
cost is real and most of it is one program at a time; four is enough to fill
the screen while it is read, and few enough that a checkout with a million
commits is not competing with itself for every core."
  :type 'integer
  :group 'vloot)

(defcustom vloot-buffer-name "*vloot*"
  "The buffer the screen is shown in."
  :type 'string
  :group 'vloot)

(defcustom vloot-project-buffer-name "*vloot: %s*"
  "The buffer one repository is shown in, named after it.

The name is a `format' string and the repository's name is what fills it, so
that two repositories asked about in one session are two buffers -- and one
of them being asked about again does not empty the other."
  :type 'string
  :group 'vloot)

(defcustom vloot-ssh-config "~/.ssh/config"
  "The ssh configuration that says which machine a host alias stands for."
  :type 'file
  :group 'vloot)

(defconst vloot-fields
  '("project" "description" "head" "pending" "version" "created" "languages"
    "dependencies" "authors" "last-change" "contributors" "url" "commits"
    "churn" "lines-of-code" "size" "license")
  "The fields onefetch knows, as `--disabled-fields' names them.

The list is the one `onefetch --disabled-fields nonsense' prints back, which
is the program's own vocabulary: a field that is not in it is a field
onefetch refuses the whole command over rather than quietly leaving out.")

;;;
;;; ====== What the screen is made of ======
;;;
;;; The screen is a list of repositories -- each a plist of what is known
;;; about it -- and drawing it is a function of that list.  Reading the
;;; directories, describing a repository, folding a block, filtering and
;;; changing the order are all the same operation: the value changes and the
;;; screen is drawn again.  What that buys is that there is one place where the
;;; buffer and the state can disagree, and it is this one.

(defvar-local vloot--repositories nil
              "The repositories of the screen, in the order it shows them.

A repository is a plist: :name, :directory, :head (the commit it is at),
:time (when that was, in seconds), :status (`pending', `running', `done' or
`failed'), :text (what onefetch said, with its colours, or nil while it is
still being asked) and :folded.")

(defvar-local vloot--queue nil
              "The directories of the repositories waiting to be asked about.")

(defvar-local vloot--reader nil
              "The process reading the directories, or nil when none is doing it.")

(defvar-local vloot--running nil
              "The onefetch processes this buffer has started and not heard back from.")

(defvar-local vloot--filter nil
              "The regexp a repository's name has to match to be shown, or nil.")

(defvar-local vloot--only nil
              "The one directory this screen is about, or nil when it is the fleet.

The screen of one repository is the fleet's screen with one repository in
it: the same mode, the same keys, the same drawing.  What this says is what
`g' asks again, what the header names, and which of the keys are worth
offering -- there is no order to change and nothing to filter.")

(defvar-local vloot--blocks nil
              "Where each block of the screen is, as (DIRECTORY START END).

Every drawing makes this list again.  It is what says where point may go
back to when the screen is drawn under it, and where the blocks begin, which
is what walking them is.")

(defun vloot--repository (directory)
  "Return what this buffer knows about DIRECTORY, or nil."
  (seq-find (lambda (repository) (equal (plist-get repository :directory) directory))
            vloot--repositories))

(defun vloot--with (repository properties)
  "Return REPOSITORY, a copy of it, with the plist PROPERTIES set in it."
  (let ((copy (copy-sequence repository))
        (rest properties))
    (while rest
      (setq copy (plist-put copy (car rest) (cadr rest))
            rest (cddr rest)))
    copy))

(defun vloot--update (directory &rest properties)
  "Set the repository of DIRECTORY from PROPERTIES, a plist."
  (setq vloot--repositories
        (mapcar (lambda (repository)
                  (if (equal (plist-get repository :directory) directory)
                    (vloot--with repository properties)
                    repository))
                vloot--repositories)))

;;;
;;; ====== Which repositories ======
;;;

(defun vloot--git (directory &rest arguments)
  "Return the output of `git' run in DIRECTORY with ARGUMENTS, or nil.

The output is what the command wrote and nothing else: a call that fails
-- a repository with no commit in it, a directory that is not one -- is nil
rather than an error, because a screen of fifty-three repositories is not
the place for one of them to stop the rest."
  (with-temp-buffer
    (let ((default-directory (file-name-as-directory (expand-file-name directory))))
      (when (eql 0 (apply #'call-process "git" nil t nil arguments))
        (string-trim (buffer-string))))))

(defun vloot--head (directory)
  "Return (COMMIT . SECONDS) of DIRECTORY's HEAD, or nil when it has none.

A repository that was created and never committed to has a HEAD that names
a branch that is not there.  It is still a repository, and the screen shows
it without a date rather than not at all."
  (when-let* ((output (vloot--git directory "log" "-1" "--format=%H %ct")))
             (when (string-match "\\`\\([0-9a-f]+\\) \\([0-9]+\\)\\'" output)
               (cons (match-string 1 output) (string-to-number (match-string 2 output))))))

(defun vloot--roots ()
  "Return the directories of `vloot-directories' that are there.

A directory that is not there is passed over rather than refused, so that a
list naming this machine's own places is still a list on another machine."
  (seq-filter #'file-directory-p (mapcar #'expand-file-name vloot-directories)))

(defun vloot--checkouts ()
  "Return the checkouts of `vloot-directories', one level down.

It is the directories the reading would find and nothing else -- a `.git'
that is a directory or the file a worktree keeps -- so that a prompt offers
what has a description to show rather than every folder beside it."
  (let ((checkouts nil))
    (dolist (root (vloot--roots))
      (dolist (directory (directory-files root t "\\`[^.]" t))
        (when (and (file-directory-p directory)
                   (file-exists-p (expand-file-name ".git" directory)))
          (push (file-name-as-directory directory) checkouts))))
    (nreverse checkouts)))

(defun vloot--toplevel (directory)
  "Return the root of the repository DIRECTORY is in, or nil.

onefetch describes a checkout, so what it is given is the root and not a
directory somewhere inside one; and a directory that is not in a repository
at all has nothing for it to describe."
  (when (file-directory-p directory)
    (when-let* ((output (vloot--git directory "rev-parse" "--show-toplevel")))
               (file-name-as-directory (expand-file-name output)))))

(defun vloot--project-directory ()
  "Return the repository `vloot-project' is asked about by default.

What point is looking at, when that is a repository: the block of the
onefetch screen it is pressed in, or the project of the buffer.  Otherwise
one of the checkouts of `vloot-directories', picked from a prompt --
nothing that is not a repository is offered, because a directory that is not
one has no description to show."
  (or (when (derived-mode-p 'vloot-mode)
        (plist-get (vloot--repository-at-point) :directory))
      (when-let* ((project (project-current))
                  (root (vloot--toplevel (project-root project))))
                 root)
      (when-let* ((checkouts (vloot--checkouts)))
                 (completing-read "Repository: " checkouts nil t))
      (user-error "No repository to describe: point is not in one, and nothing under %s is"
                  (mapconcat #'abbreviate-file-name vloot-directories ", "))))

(defconst vloot--read-script
  (concat "for root in \"$@\"; do\n"
          "  for directory in \"$root\"/*/; do\n"
          "    [ -e \"${directory}.git\" ] || continue\n"
          "    printf '%s\\000' \"$directory\"\n"
          "    git -C \"$directory\" log -1 --format='%H %ct' 2>/dev/null | tr -d '\\n'\n"
          "    printf '\\000'\n"
          "  done\n"
          "done\n")
  "The shell that reads the repositories, one level under each directory.

It walks the directories it is given, and for every directory with a `.git'
in it -- the directory of a checkout, or the file a worktree keeps -- it
prints two fields ended by a NUL: the directory, and the commit it is at
with the date of that commit, which is empty for a repository that has no
commit yet.

A NUL ends a field because a directory name may hold anything else,
spaces and newlines included, and a screen of one's own repositories is not
the place to discover that a name had a space in it.  It is one process and
not one per repository: this is what the screen would otherwise be waiting
for.")

(defun vloot--split-records (text)
  "Return the records in TEXT as (DIRECTORY . REVISION) pairs, and the rest.

TEXT is what the reading has said so far, which is not a whole number of
records: a field may have arrived without the one it belongs with, and the
last one is the beginning of the next record.  That beginning comes back
beside the records, so that it is read again with what comes after it rather
than on its own -- the answer is a pipe, and a pipe says as much as it has
when it has it."
  (let* ((fields (split-string text "\0" nil))
         (rest (car (last fields)))
         (complete (butlast fields))
         (records nil))
    ;; A record is two fields, a directory and a revision.  A field whose
    ;; partner has not arrived is the beginning of a record, not one.
    (when (= 1 (% (length complete) 2))
      (setq rest (concat (car (last complete)) "\0" rest)
            complete (butlast complete)))
    (while (cdr complete)
      (push (cons (pop complete) (pop complete)) records))
    (cons (nreverse records) rest)))

(defun vloot--read ()
  "Start reading the repositories of `vloot-directories'.

The reading is a process of its own, so that nothing is waited for: the
screen is drawn at once, and each repository is added to it -- and asked
about -- as it is found.  That is also what a refresh is: what the screen
already says of a repository is kept until the new answer arrives."
  (vloot--stop-reading)
  (unless (executable-find "git")
    (user-error "Git is not installed, so there are no repositories to read"))
  (let* ((buffer (current-buffer))
         (pending "")
         (seen nil)
         (process (make-process
                   :name "vloot read"
                   :command (append (list "sh" "-c" vloot--read-script
                                          "vloot")
                                    (vloot--roots))
                   :connection-type 'pipe
                   :noquery t
                   :coding 'utf-8-unix
                   :filter (lambda (_process text)
                             (let* ((answer (vloot--split-records
                                             (concat pending text)))
                                    (records (car answer)))
                               (setq pending (cdr answer))
                               (when (and records (buffer-live-p buffer))
                                 (with-current-buffer buffer
                                   (dolist (record records)
                                     (push (car record) seen)
                                     (vloot--found (car record) (cdr record))
                                     (vloot--pump))
                                   (when (get-buffer-window buffer)
                                     (vloot--render))))))
                   :sentinel (lambda (process _event)
                               (when (and (memq (process-status process) '(exit signal))
                                          (buffer-live-p buffer))
                                 (with-current-buffer buffer
                                   (setq vloot--reader nil)
                                   ;; A repository that is not there any more
                                   ;; is not on the screen any more -- unless
                                   ;; the reading was given up on, in which case
                                   ;; what it did not reach is still there.
                                   (unless (process-get process 'vloot-cancelled)
                                     (setq vloot--repositories
                                           (seq-filter
                                            (lambda (repository)
                                              (member (plist-get repository :directory)
                                                      seen))
                                            vloot--repositories)))
                                   (vloot--render)))))))
    (setq vloot--reader process)
    process))

(defun vloot--stop-reading ()
  "Stop the process that is reading the repositories, when there is one."
  (let ((process vloot--reader))
    (when (process-live-p process)
      (process-put process 'vloot-cancelled t)
      (delete-process process)))
  (setq vloot--reader nil))

(defun vloot--found (directory revision)
  "Add DIRECTORY, found at REVISION, to the screen and ask onefetch about it.

REVISION is what git said about it -- the commit and when that was, or
nothing at all for a repository that has no commit.  What the screen already
said of that repository is kept: a refresh should not make the screen go
blank, and a block a reader folded should stay folded."
  (let* ((directory (file-name-as-directory directory))
         (fields (split-string revision " " t))
         (old (vloot--repository directory))
         (repository
          (vloot--with
           (list :name (file-name-nondirectory (directory-file-name directory))
                 :directory directory
                 :head (car fields)
                 :time (and (cadr fields) (string-to-number (cadr fields))))
           (if old
             (list :text (plist-get old :text)
                   :message (plist-get old :message)
                   :folded (plist-get old :folded)
                   :status 'pending)
             (list :status 'pending)))))
    (setq vloot--repositories
          (vloot--in-order
           (append (seq-remove (lambda (one) (equal (plist-get one :directory) directory))
                               vloot--repositories)
                   (list repository))))
    (vloot--ask repository)))

(defun vloot--in-order (repositories)
  "Return REPOSITORIES in the order `vloot-order' asks for."
  (if (eq vloot-order 'recent)
    (sort repositories
          (lambda (one two)
            (let ((one-time (plist-get one :time))
                  (two-time (plist-get two :time)))
              (cond ((and one-time two-time (/= one-time two-time))
                     (> one-time two-time))
                    ((and one-time (not two-time)) t)
                    ((and two-time (not one-time)) nil)
                    (t (string< (plist-get one :name) (plist-get two :name)))))))
    (sort repositories
          (lambda (one two) (string< (plist-get one :name) (plist-get two :name))))))

;;;
;;; ====== Asking onefetch ======
;;;

(defun vloot--apply-face (beg end face)
  "Put a face on the text from BEG to END, namely FACE.

`ansi-color' asks a function to do this, and the default one puts an
overlay on the text.  The screen keeps the colours as properties of the
characters instead, so that they are the buffer's own text and not a layer
over it that the next redrawing of the screen would have to put back."
  (put-text-property beg end 'face face))

(defun vloot--described (output)
  "Return OUTPUT, onefetch's own, with its escape codes turned into faces.

Every sequence that is not a colour -- the one that turns the terminal's
line wrapping off around the drawing -- is deleted, so what comes back is
exactly the characters onefetch printed, in the colours it printed them."
  (with-temp-buffer
    (insert output)
    (let ((ansi-color-apply-face-function #'vloot--apply-face))
      (ansi-color-apply-on-region (point-min) (point-max)))
    (buffer-string)))

(defun vloot--reason (status message output)
  "Return why a description failed, from STATUS, MESSAGE and OUTPUT.
The answer is one line: the part of it a reader looks at.

onefetch says what went wrong on standard error, in the shape a Rust program
reports an error in: the error, a blank line, `Caused by:', and the reason
indented under it.  The reason is what the screen shows, because it is the
only line of that which says something about the repository."
  (let ((lines (seq-filter (lambda (line) (not (string-empty-p (string-trim line))))
                           (split-string (concat message "\n" output) "\n"))))
    (cond
      (lines (string-trim (car (last lines))))
      ((zerop status) "onefetch said nothing")
      (t (format "onefetch exited with %s" status)))))

(defvar vloot--cache (make-hash-table :test #'equal)
  "What onefetch has said, by repository, commit and arguments.

A description is worth keeping for the session it was got in, and for no
longer: the same commit described with the same arguments would be the same
words, and a file on disk would have to say when it stopped being true -- a
working tree that was edited, a branch that was fetched.")

(defun vloot--cache-key (repository)
  "Return what a description of REPOSITORY depends on, as a key."
  (list (plist-get repository :directory)
        (plist-get repository :head)
        vloot-arguments))

(defun vloot--ask (repository)
  "Describe REPOSITORY from `vloot--cache', or queue it to be asked.

Return non-nil when the answer was already there and has been put in place,
nil when the repository is waiting its turn: what was described in this
session is on the screen at once, and the rest arrives."
  (if-let* ((cached (gethash (vloot--cache-key repository)
                             vloot--cache)))
           (progn
             (vloot--update (plist-get repository :directory)
                            :text cached :status 'done :message nil)
             t)
           (let ((directory (plist-get repository :directory)))
             (when (and (not (eq (plist-get repository :status) 'running))
                        (not (member directory vloot--queue)))
               (setq vloot--queue
                     (append vloot--queue (list directory))))
             nil)))

(defun vloot--describe (&optional only)
  "Ask onefetch about the repositories this buffer cannot describe.

ONLY, when it is given, is a list of directories to limit it to.  A
description that is in `vloot--cache' is not asked for again: it is
put in place, and the repository shows it at once."
  (unless (executable-find vloot-executable)
    (user-error "%s is not installed, so there is nothing to ask it"
                vloot-executable))
  (dolist (repository vloot--repositories)
    (when (or (null only) (member (plist-get repository :directory) only))
      (vloot--ask repository)))
  (vloot--pump))

(defun vloot--only-fill (directory)
  "Read DIRECTORY's HEAD and ask onefetch about it.

A screen of one repository reads what the fleet's reading would have said of
it -- the commit it is at and when that was -- with one git call rather than
a process that walks the directories, and asks onefetch in the background
like every other description."
  (let* ((head (and (executable-find "git") (vloot--head directory)))
         (revision (when head (format "%s %s" (car head) (cdr head)))))
    (vloot--found directory (or revision ""))
    (vloot--describe (list (file-name-as-directory (expand-file-name directory))))))

(defun vloot--pump ()
  "Start as many repositories as `vloot-parallelism' allows."
  (while (and vloot--queue
              (< (length vloot--running) vloot-parallelism))
    (vloot--start (pop vloot--queue))))

(defun vloot--start (directory)
  "Ask onefetch about DIRECTORY, in the background."
  (let* ((buffer (current-buffer))
         (output (generate-new-buffer " *vloot output*"))
         (errors (generate-new-buffer " *vloot errors*"))
         (process (make-process
                   :name (format "onefetch %s"
                                 (file-name-nondirectory (directory-file-name directory)))
                   :buffer output
                   :stderr errors
                   :command (append (list vloot-executable)
                                    vloot-arguments
                                    (list directory))
                   :connection-type 'pipe
                   :noquery t
                   :coding 'utf-8-unix
                   :sentinel (lambda (process _event)
                               (when (memq (process-status process) '(exit signal))
                                 (vloot--finish process buffer output
                                                errors))))))
    (process-put process 'vloot-directory directory)
    (push process vloot--running)
    (vloot--update directory :status 'running)))

(defun vloot--finish (process buffer output errors)
  "Take what PROCESS, onefetch, said, and put it in BUFFER's screen.

OUTPUT is the buffer its output was collected in and ERRORS the one its
standard error was, and both are killed here: they have said what they had
to say, and the screen is what keeps it."
  (let ((status (process-exit-status process))
        (text (with-current-buffer output (buffer-string)))
        (message (string-trim (with-current-buffer errors (buffer-string))))
        (directory (process-get process 'vloot-directory)))
    (when (buffer-live-p buffer)
      (with-current-buffer buffer
        (setq vloot--running (delq process vloot--running))
        ;; A process the screen has given up on says nothing: it was killed
        ;; because its answer would have been about arguments that are no
        ;; longer the ones being asked with.
        (unless (process-get process 'vloot-cancelled)
          (let ((described (and (zerop status)
                                (not (string-empty-p (string-trim text)))
                                (vloot--described text))))
            (if described
              (progn
                (when-let* ((repository (vloot--repository directory)))
                           (puthash (vloot--cache-key repository)
                                    described vloot--cache))
                (vloot--update directory :text described
                               :status 'done :message nil))
              (vloot--update directory :status 'failed
                             :message (vloot--reason
                                       status message text))))
          (vloot--pump)
          (when (get-buffer-window buffer)
            (vloot--render)))))
    (kill-buffer output)
    (kill-buffer errors)))

(defun vloot--cancel ()
  "Stop the processes this screen started, and what is waiting for one.

A repository whose answer was being fetched is left waiting rather than
answering: what it was being asked has changed, and it will be asked again."
  (vloot--stop-reading)
  (dolist (process vloot--running)
    (when-let* ((directory (process-get process 'vloot-directory)))
               (vloot--update directory :status 'pending))
    (when (process-live-p process)
      (process-put process 'vloot-cancelled t)
      (delete-process process)))
  (setq vloot--running nil
        vloot--queue nil))

;;;
;;; ====== Drawing it ======
;;;

(defun vloot--ago (time &optional now)
  "Return TIME, in seconds since the epoch, as onefetch says a date.

NOW is the time to measure from, and is the present when it is not given.
What onefetch says comes from the `time-humanize' crate, and this says the
same things in the same words: `now' for what has just happened, a count and
a unit for the rest, an article where the count is one, and `in' in front of
a date that has not come yet -- `6 hours ago', `a year ago', `in a day'."
  (let* ((delta (- (or now (float-time)) time))
         (past (> delta 0))
         (seconds (abs delta))
         (minutes (round (/ seconds 60)))
         (hours (round (/ seconds 3600)))
         (days (round (/ seconds 86400)))
         (months (max 2 (round (/ seconds (* 30.44 86400)))))
         (years (max 2 (round (/ seconds (* 365.25 86400)))))
         (phrase (cond ((< seconds 45) "now")
                       ((< seconds 90) "a minute")
                       ((< seconds (* 45 60)) (format "%d minutes" minutes))
                       ((< seconds (* 90 60)) "an hour")
                       ((< seconds (* 24 3600)) (format "%d hours" hours))
                       ((< seconds (* 42 3600)) "a day")
                       ((< seconds (* 30 86400)) (format "%d days" days))
                       ((< seconds (* 45 86400)) "a month")
                       ((< seconds (* 365 86400)) (format "%d months" months))
                       ((< seconds (* 545 86400)) "a year")
                       (t (format "%d years" years)))))
    (cond ((equal phrase "now") phrase)
          (past (concat phrase " ago"))
          (t (concat "in " phrase)))))

(defun vloot--shown ()
  "Return the repositories the screen shows, in the order it shows them."
  (if (or (null vloot--filter) (string-empty-p vloot--filter))
    vloot--repositories
    (seq-filter (lambda (repository)
                  (string-match-p vloot--filter (plist-get repository :name)))
                vloot--repositories)))

(defun vloot--heading (repository)
  "Return the heading line of REPOSITORY, as text with its faces.

It says the repository's name, when it last changed, and -- while onefetch
has not answered yet -- an ellipsis, which is this module's own way of
saying that the block under it is still being written."
  (let ((status (plist-get repository :status))
        (time (plist-get repository :time)))
    (concat (propertize (if (plist-get repository :folded) "▸" "▾") 'face 'bold)
            " "
            (propertize (plist-get repository :name) 'face 'bold)
            (if time
              (concat (propertize "  ·  " 'face 'shadow)
                      (propertize (vloot--ago time) 'face 'shadow))
              "")
            (if (memq status '(pending running))
              (concat (propertize "  ·  " 'face 'shadow)
                      (propertize "…" 'face 'shadow))
              ""))))

(defun vloot--key-hints ()
  "Return the keys the screen is read with, as a list of what they do.

A screen of one repository is offered the keys that mean something there:
there is no order to change and nothing to filter, and a key that would do
nothing is not a key worth naming."
  (append '("g again" "r this one" "RET Magit" "o dired" "b browser"
            "TAB fold")
          (unless vloot--only
            (append '("s order")
                    (if vloot--filter '("F everything") '("f filter"))))
          '("m onefetch's options")))

(defun vloot--only-state ()
  "Return what the screen of one repository says of how far it has got."
  (pcase (plist-get (vloot--repository vloot--only) :status)
         ('done "described")
         ('failed "onefetch would not describe it")
         ('running "asking onefetch about it")
         (_ "waiting for onefetch")))

(defun vloot--render-header ()
  "Insert what the screen is, how far it has got, and the keys that read it."
  (let* ((total (length vloot--repositories))
         (shown (length (vloot--shown)))
         ;; A repository onefetch refused to describe has been described:
         ;; what it has to say about it is why it will not.
         (described (seq-count (lambda (repository)
                                 (memq (plist-get repository :status) '(done failed)))
                               vloot--repositories)))
    (insert (propertize
             ;; One repository says which one rather than how many: the
             ;; count of one is the block's heading, and the directory is
             ;; what tells two checkouts of the same name apart.
             (if vloot--only
               (format "onefetch · %s · %s"
                       (file-name-nondirectory (directory-file-name vloot--only))
                       (abbreviate-file-name (directory-file-name vloot--only)))
               (format "onefetch · %d %s%s"
                       total
                       (if (= total 1) "repository" "repositories")
                       (if vloot-directories
                         (format " in %s"
                                 (mapconcat #'abbreviate-file-name
                                            vloot-directories ", "))
                         "")))
             'face 'bold)
            "\n")
    (insert (propertize
             (string-join
              (delq nil
                    (if vloot--only
                      (list (vloot--only-state)
                            (and (/= shown total) (format "%d shown" shown)))
                      (list (if (eq vloot-order 'recent)
                              "the last change first" "by name")
                            (cond ((process-live-p vloot--reader)
                                   "reading the repositories")
                                  ((zerop total) "nothing to describe")
                                  ((= described total) (format "all %d described" total))
                                  (t (format "%d of %d described" described total)))
                            (and vloot--filter
                                 (format "only “%s”" vloot--filter))
                            (and (/= shown total) (format "%d shown" shown)))))
              " · ")
             'face 'shadow)
            "\n")
    (insert (propertize (string-join (vloot--key-hints) " · ") 'face 'shadow)
            "\n"
            ;; As wide as the widest line onefetch prints for a repository with
            ;; three languages in it, which is what the blocks are.
            (propertize (make-string 78 ?─) 'face 'shadow)
            "\n")))

(defun vloot--render-repository (repository)
  "Insert the block of REPOSITORY, heading and all.

A repository onefetch refused is its heading and the reason, and not what
onefetch used to say about it: the refusal is the newer thing."
  (let ((start (point))
        (text (plist-get repository :text))
        (status (plist-get repository :status)))
    (insert (vloot--heading repository) "\n")
    (unless (plist-get repository :folded)
      (cond
        ((eq status 'failed)
         (insert (propertize (format "  %s\n" (plist-get repository :message))
                             'face 'error)))
        (text
          (insert text)
          (unless (bolp) (insert "\n")))))
    (push (list (plist-get repository :directory) start (point)) vloot--blocks)
    ;; The whole block carries the repository it describes, so that a key
    ;; pressed anywhere in it -- or on the line under it -- knows which one.
    (put-text-property start (point) 'vloot-repository repository)
    (insert "\n")))

(defun vloot--render ()
  "Draw the screen in this buffer, and put point back where it was."
  (let ((inhibit-read-only t)
        (position (vloot--position)))
    (erase-buffer)
    (setq vloot--blocks nil)
    (vloot--render-header)
    (let ((shown (vloot--shown)))
      (cond
        (shown
          (dolist (repository shown)
            (vloot--render-repository repository)))
        ;; Nothing found yet is not nothing there: while the directories are
        ;; being read the screen is empty because the answer is coming.  A
        ;; screen of one repository says nothing about the directories: what
        ;; it is about is one of them, and it is the buffer's name.
        ((and (null vloot--repositories)
              (null vloot--only)
              (not (process-live-p vloot--reader)))
         (insert (propertize (format "  nothing under %s is a repository\n"
                                     (mapconcat #'abbreviate-file-name
                                                vloot-directories ", "))
                             'face 'shadow)))
        ((null vloot--repositories) nil)
        (t
          (insert (propertize (format "  no repository matches “%s”\n"
                                      vloot--filter)
                              'face 'shadow)))))
    (if position
      (vloot--restore position)
      (goto-char (point-min)))))

(defun vloot--position ()
  "Return where point is, as (DIRECTORY . OFFSET), or nil when it is nowhere."
  (when-let* ((repository (vloot--repository-at-point))
              (block (seq-find (lambda (block)
                                 (equal (nth 0 block) (plist-get repository :directory)))
                               vloot--blocks)))
             (cons (nth 0 block) (- (point) (nth 1 block)))))

(defun vloot--restore (position)
  "Put point back at POSITION, when it is still there.
POSITION is a (DIRECTORY . OFFSET) pair.

A block that was folded while point was in it is shorter than it was, and
point ends at its heading rather than past it."
  (when position
    (when-let* ((block (seq-find (lambda (block) (equal (nth 0 block) (car position)))
                                 vloot--blocks)))
               (goto-char (min (+ (nth 1 block) (cdr position))
                               (max (nth 1 block) (1- (nth 2 block))))))))

;;;
;;; ====== At point ======
;;;

(defun vloot--repository-at-point ()
  "Return the repository whose block point is in, or nil.

Point is in a block when it is on its text; a point on the blank line under
a block is in the block above it, which is what the keys that act on \"this
repository\" read."
  (or (get-text-property (point) 'vloot-repository)
      (and (> (point) (point-min))
           (get-text-property (1- (point)) 'vloot-repository))))

(defun vloot--directory-at-point ()
  "Return the directory of the repository point is in, or say there is none."
  (if-let* ((repository (vloot--repository-at-point)))
           (plist-get repository :directory)
           (user-error "Point is not in a repository")))

(defun vloot--walk (step)
  "Move to the heading of the next repository, or back one with STEP -1."
  (let* ((starts (sort (mapcar #'cadr vloot--blocks) #'<))
         (target (if (> step 0)
                   (seq-find (lambda (start) (> start (line-end-position))) starts)
                   (car (last (seq-take-while (lambda (start)
                                                (< start (line-beginning-position)))
                                              starts))))))
    (if target
      (goto-char target)
      (message "That is the %s repository" (if (> step 0) "last" "first")))))

;;;
;;; ====== The screen ======
;;;

(defvar-keymap vloot-mode-map
               :doc "The keys the onefetch screen is read with."
               :parent special-mode-map
               "n" #'vloot-next
               "p" #'vloot-previous
               "TAB" #'vloot-toggle
               "<backtab>" #'vloot-toggle-all
               "RET" #'vloot-magit
               "m" #'vloot-options
               "o" #'vloot-dired
               "b" #'vloot-browse
               "r" #'vloot-refresh-one
               "s" #'vloot-sort
               "f" #'vloot-filter
               "F" #'vloot-clear-filter
               "?" #'describe-mode)

(define-derived-mode vloot-mode special-mode "onefetch"
  "The screen of every repository, as onefetch describes it.

The blocks are in the order `vloot-order' asks for, and the text in
them is onefetch's own: its escape codes are the colours, so a block is what
the program prints, character for character.  Lines are not wrapped, because
the drawing is not wrapped either.

`g' asks about every repository again, `n' and `p' walk them, `TAB' folds
the block point is in, and `m' is the options onefetch is asked with.
`vloot-project' is this mode with one block in it, for one repository, in a
buffer named after it."
  (setq-local truncate-lines t
              revert-buffer-function #'vloot--revert
              vloot--repositories nil
              vloot--queue nil
              vloot--reader nil
              vloot--running nil
              vloot--blocks nil
              vloot--filter nil)
  ;; Closing the screen stops the questions it was asking: a checkout with a
  ;; million commits takes seconds, and nobody wants that spent on a buffer
  ;; that is gone.
  (add-hook 'kill-buffer-hook #'vloot--cancel nil t))

(defun vloot--revert (&rest _)
  "Ask onefetch about every repository again, and draw the screen again."
  (vloot-refresh))

;;;
;;; ====== Reading it ======
;;;

(defun vloot-next ()
  "Move to the next repository of the screen."
  (interactive)
  (vloot--walk 1))

(defun vloot-previous ()
  "Move to the previous repository of the screen."
  (interactive)
  (vloot--walk -1))

(defun vloot-toggle ()
  "Fold, or open, the block of the repository point is in."
  (interactive)
  (let* ((repository (vloot--repository-at-point))
         (directory (plist-get repository :directory)))
    (unless directory (user-error "Point is not in a repository"))
    (vloot--update directory
                   :folded (not (plist-get (vloot--repository directory)
                                           :folded)))
    (vloot--render)))

(defun vloot-toggle-all ()
  "Fold every block, or open every one, whichever there is more of."
  (interactive)
  (let ((fold (seq-some (lambda (repository) (not (plist-get repository :folded)))
                        (vloot--shown))))
    (dolist (repository (vloot--shown))
      (vloot--update (plist-get repository :directory) :folded fold))
    (vloot--render)))

(defun vloot-sort ()
  "Show the repositories by name, or by the last change, one after the other."
  (interactive)
  (setq vloot-order (if (eq vloot-order 'recent) 'name 'recent))
  (setq vloot--repositories
        (vloot--in-order vloot--repositories))
  (vloot--render)
  (message "The repositories, %s"
           (if (eq vloot-order 'recent) "the last change first" "by name")))

(defun vloot-filter (pattern)
  "Show only the repositories whose name matches PATTERN.

PATTERN is a regexp, and an empty one shows every repository, which is what
`F' does as well."
  (interactive (list (read-regexp "Only the repositories matching"
                                  vloot--filter)))
  (setq vloot--filter (unless (string-empty-p pattern) pattern))
  (vloot--render)
  (message "%s" (if vloot--filter
                  (format "Only the repositories matching %s" vloot--filter)
                  "Every repository")))

(defun vloot-clear-filter ()
  "Show every repository again."
  (interactive)
  (setq vloot--filter nil)
  (vloot--render))

(defun vloot-magit ()
  "Show the Magit status of the repository point is in."
  (interactive)
  (magit-status (vloot--directory-at-point)))

(defun vloot-dired ()
  "Open the directory of the repository point is in, in Dired."
  (interactive)
  (dired-other-window (vloot--directory-at-point)))

(defun vloot-browse ()
  "Open the page of the repository point is in, in the browser."
  (interactive)
  (let ((directory (vloot--directory-at-point)))
    (if-let* ((url (vloot-remote-url directory)))
             (browse-url (vloot-web-url url))
             (user-error "%s has no remote to open" (abbreviate-file-name directory)))))

;;;
;;; ====== Where a repository came from ======
;;;

(defun vloot-remote-url (directory)
  "Return the URL of DIRECTORY's `origin', or of its first remote, or nil."
  (or (vloot--git directory "remote" "get-url" "origin")
      (when-let* ((remotes (vloot--git directory "remote"))
                  (first (car (split-string remotes "\n" t))))
                 (vloot--git directory "remote" "get-url" first))))

(defun vloot--ssh-hostname (alias)
  "Return the machine ssh's ALIAS stands for, or nil when it is not an alias.

`~/.ssh/config' is a list of `Host NAME' blocks, each with its own settings,
and a `HostName' in one of them is the machine that block's names are for.
The configuration on this machine reaches GitHub as `Host personal.github.com'
with a `HostName github.com' under it, because the key that is registered
there is GitHub's -- so the alias is what a remote says and the host name is
what the page is at."
  (let ((config (expand-file-name vloot-ssh-config))
        (current nil)
        (hostname nil))
    (when (file-readable-p config)
      (with-temp-buffer
        (insert-file-contents config)
        (goto-char (point-min))
        (while (and (not hostname) (not (eobp)))
          (cond ((looking-at "^[ \t]*[Hh]ost[ \t]+\\([^ \t\r\n]+\\)")
                 (setq current (unless (equal (match-string 1) "*")
                                 (match-string 1))))
                ((and (equal current alias)
                      (looking-at "^[ \t]*[Hh]ost[Nn]ame[ \t]+\\([^ \t\r\n]+\\)"))
                 (setq hostname (match-string 1))))
          (forward-line 1))))
    hostname))

(defun vloot-web-url (url)
  "Return URL, the remote a repository has, as the page a browser opens.

A remote is written three ways -- `git@github.com:owner/repo.git',
`ssh://git@codeberg.org/owner/repo.git' and
`https://gitlab.com/owner/repo.git' -- and all of them name a page whose
address is the host and the path: without the protocol the repository was
cloned with, and without the `.git' on the end.  The host is the one the ssh
configuration says an alias stands for, because an alias is a name only ssh
knows.  Something that is not a remote at all -- a path on this machine --
comes back as it came."
  (let ((trimmed (string-trim url)))
    (if (string-match
         (concat "\\`\\(?:[[:alpha:]][[:alnum:]+.-]*://\\)?"
                 "\\(?:[^@/]+@\\)?\\([^:/]+\\)[:/]"
                 "\\([^[:space:]]+\\)\\'")
         trimmed)
      (let ((host (match-string 1 trimmed))
            (path (match-string 2 trimmed)))
        (format "https://%s/%s"
                (or (vloot--ssh-hostname host) host)
                (string-remove-suffix ".git" (string-remove-suffix "/" path))))
      trimmed)))

;;;
;;; ====== Asking again ======
;;;

(defun vloot-refresh ()
  "Ask onefetch about every repository again.

What the screen already says is kept until the new answer arrives, so that
refreshing it does not empty it: a block a reader is in the middle of is
still there, saying the old thing, while it says it again.  The screen of
one repository asks about that one and walks nothing -- the fleet is not
what it is showing, and the descriptions of the fleet are not what it is
giving up -- and what the other repositories were described as is kept."
  (interactive)
  (vloot--cancel)
  (if vloot--only
    (progn
      (when-let* ((repository (vloot--repository vloot--only)))
                 (remhash (vloot--cache-key repository) vloot--cache))
      (vloot--only-fill vloot--only))
    (clrhash vloot--cache)
    (vloot--read))
  (vloot--render))

(defun vloot-refresh-one ()
  "Ask onefetch about the repository point is in, again."
  (interactive)
  (let* ((repository (vloot--repository-at-point))
         (directory (plist-get repository :directory)))
    (unless directory (user-error "Point is not in a repository"))
    (remhash (vloot--cache-key repository) vloot--cache)
    (vloot--describe (list directory))
    (vloot--render)))

;;;
;;; ====== onefetch's own options ======
;;;
;; The flags are what makes onefetch say one thing rather than another, and
;; the ones worth changing while the screen is looked at are here.  Every one
;; of them changes `vloot-arguments' and asks again, because the
;; arguments are part of what a description is: the same commit described with
;; the art left out is a different description.

(defun vloot--redescribe ()
  "Ask onefetch about every repository, with the arguments as they are now."
  (when (derived-mode-p 'vloot-mode)
    (vloot--cancel)
    (vloot--describe)
    (vloot--render)))

(defun vloot--option-values (option)
  "Return the values `vloot-arguments' gives OPTION, which takes many.

A value is everything after the option until the next one: that is how
onefetch takes `--disabled-fields a b' from a command line, and what it
would take here."
  (let ((arguments (cdr (member option vloot-arguments)))
        (values nil))
    (while (and arguments (not (string-prefix-p "--" (car arguments))))
      (push (pop arguments) values))
    (nreverse values)))

(defun vloot--set-option (option values)
  "Give OPTION the VALUES in `vloot-arguments', replacing what it had.

VALUES that are nil take the option out altogether, which is what leaves it
to onefetch's own default."
  (let ((kept nil)
        (rest vloot-arguments))
    (while rest
      (if (equal (car rest) option)
        (progn
          (pop rest)
          (while (and rest (not (string-prefix-p "--" (car rest))))
            (pop rest)))
        (push (pop rest) kept)))
    (setq vloot-arguments
          (append (nreverse kept) (when values (cons option values))))))

(defun vloot-toggle-flag (flag)
  "Turn FLAG, one of onefetch's own, on or off.
The screen is described again.

The flag is what the message names, because half of onefetch's flags are
`--no-'-something, and the readable version of one is the menu's own: it
says what leaving the thing out means rather than what the switch is
called."
  (let ((was (member flag vloot-arguments)))
    (if was
      (setq vloot-arguments (delete flag vloot-arguments))
      (setq vloot-arguments (append vloot-arguments (list flag))))
    (vloot--redescribe)
    (message "onefetch %s %s" flag (if was "off" "on"))))

(defun vloot-set-count (option prompt)
  "Set OPTION, one of onefetch's counts, from a number asked at PROMPT.

A number of zero or less takes the option out, which leaves the count to
onefetch's own default rather than asking for none of a thing."
  (let* ((current (car (vloot--option-values option)))
         (number (read-number (concat prompt ": ")
                              (and current (string-to-number current)))))
    (vloot--set-option option (and (> number 0) (list (number-to-string number))))
    (vloot--redescribe)
    (message "%s: %s" prompt (if (> number 0) number "onefetch's own"))))

(defun vloot-set-authors ()
  "How many authors onefetch shows for a repository."
  (interactive)
  (vloot-set-count "--number-of-authors" "Authors to show"))

(defun vloot-set-languages ()
  "How many languages onefetch shows for a repository."
  (interactive)
  (vloot-set-count "--number-of-languages" "Languages to show"))

(defun vloot-set-churns ()
  "How many files onefetch shows in the churn of a repository."
  (interactive)
  (vloot-set-count "--number-of-file-churns" "File churns to show"))

(defun vloot-set-fields ()
  "Choose the fields onefetch shows, from the fields it knows."
  (interactive)
  (let* ((disabled (vloot--option-values "--disabled-fields"))
         (shown (seq-difference vloot-fields disabled))
         (chosen (completing-read-multiple "The fields to show: "
                                           vloot-fields nil t
                                           (mapconcat #'identity shown ","))))
    (vloot--set-option "--disabled-fields"
                       (seq-difference vloot-fields chosen))
    (vloot--redescribe)
    (message "The fields shown: %s" (if chosen (string-join chosen ", ") "none"))))

(defmacro vloot--def-toggle (name flag description)
  "Define the command NAME, which turns FLAG, one of onefetch's, on and off.

DESCRIPTION is what the flag is about, which is what the command's own
docstring calls it -- `the art' rather than `--no-art', which is a flag that
turns a thing off and is read better the other way round."
  `(defun ,name ()
     ,(format "Turn %s on or off, and describe the repositories again." description)
     (interactive)
     (vloot-toggle-flag ,flag)))

(vloot--def-toggle vloot-toggle-art
  "--no-art" "the art")
(vloot--def-toggle vloot-toggle-palette
  "--no-color-palette" "the palette")
(vloot--def-toggle vloot-toggle-title
  "--no-title" "the title above each block")
(vloot--def-toggle vloot-toggle-bold
  "--no-bold" "bold")
(vloot--def-toggle vloot-toggle-times
  "--iso-time" "the dates as ISO 8601")
(vloot--def-toggle vloot-toggle-bots
  "--no-bots" "commits by bots, left out")
(vloot--def-toggle vloot-toggle-merges
  "--no-merges" "merge commits, left out")
(vloot--def-toggle vloot-toggle-email
  "--email" "the authors' addresses")
(vloot--def-toggle vloot-toggle-hidden
  "--include-hidden" "hidden files, counted")

;; `transient' is asked for when the menu is opened, and not when this file is
;; read: the menu is a thing pressed at a screen, so a screen is also the
;; latest moment it can be needed.  It is defined then, once.
(defun vloot-options ()
  "Onefetch's own options, in a menu."
  (interactive)
  (require 'transient)
  (unless (fboundp 'vloot-menu)
    (vloot--define-menu))
  (call-interactively #'vloot-menu))

(defun vloot--define-menu ()
  "Define `vloot-menu', the options of the screen.
Transient is here when this is called, and the menu is made once."
  (transient-define-prefix vloot-menu ()
                           "onefetch: what the screen asks for, and what it shows."
                           [["the screen"
                             ("g" "ask about every repository again" vloot-refresh)
                             ("r" "ask about this one again" vloot-refresh-one)
                             ("s" "the order of the repositories" vloot-sort)
                             ("f" "only the repositories whose name matches" vloot-filter)
                             ("F" "every repository again" vloot-clear-filter)]
                            ["what is drawn"
                             ("a" "the art, on and off" vloot-toggle-art :transient t)
                             ("p" "the palette, on and off" vloot-toggle-palette :transient t)
                             ("t" "the title, on and off" vloot-toggle-title :transient t)
                             ("b" "bold, on and off" vloot-toggle-bold :transient t)
                             ("i" "the dates as ISO 8601" vloot-toggle-times :transient t)
                             ("B" "commits by bots, left out" vloot-toggle-bots :transient t)
                             ("M" "merge commits, left out" vloot-toggle-merges :transient t)
                             ("e" "the authors' addresses" vloot-toggle-email :transient t)
                             ("h" "hidden files, counted" vloot-toggle-hidden :transient t)]
                            ["how much of it"
                             ("A" "how many authors" vloot-set-authors)
                             ("L" "how many languages" vloot-set-languages)
                             ("C" "how many file churns" vloot-set-churns)
                             ("d" "the fields shown" vloot-set-fields)]]))

;;;###autoload

;;;###autoload
(defun vloot ()
  "Show every repository of `vloot-directories' as onefetch describes it.

Nothing is waited for: the window opens at once and the reading starts in
the background, so the directories are walked and the repositories described
while the screen is being read -- `vloot-parallelism' of them at a
time, what was described earlier in this session at once.  The keys are
under the rule at the top of the buffer, and `m' is onefetch's own options."
  (interactive)
  (let ((buffer (get-buffer-create vloot-buffer-name)))
    (with-current-buffer buffer
      (unless (derived-mode-p 'vloot-mode)
        (vloot-mode))
      (vloot--read)
      (vloot--render))
    (pop-to-buffer buffer)))

;;;###autoload

;;;###autoload
(defun vloot-project (&optional directory)
  "Show DIRECTORY, one repository, as onefetch describes it.

This is the screen of `vloot' with one repository in it: the same
mode, the same keys, the same block -- the languages and how much of each,
the authors, the art, in the colours onefetch prints them in.  Nothing is
walked to find it: the repository point is in is the one asked about -- the
block of the fleet's screen, or the project of the buffer -- and from
anywhere else it is picked from the checkouts under `vloot-directories'.
A prefix argument asks for a directory of one's own instead.  What is drawn
is the fleet's description of that repository, kept in the same cache by
directory, commit and arguments, so a repository described on one screen is
on the other at once; `g' asks it again and touches nothing else.

A directory that is not in a repository is refused rather than described:
onefetch has nothing to say about one, and a screen of a failure is not
what was asked for."
  (interactive
    (list (if current-prefix-arg
            (read-directory-name
             "Repository: "
             (or (when-let* ((project (project-current)))
                            (project-root project))
                 default-directory))
            (vloot--project-directory))))
  (let* ((wanted (or directory default-directory))
         (root (or (vloot--toplevel wanted)
                   (user-error "%s is not in a repository, so onefetch has nothing to describe"
                               (abbreviate-file-name (expand-file-name wanted)))))
         (buffer (get-buffer-create
                  (format vloot-project-buffer-name
                          (file-name-nondirectory (directory-file-name root))))))
    (with-current-buffer buffer
      (unless (derived-mode-p 'vloot-mode)
        (vloot-mode))
      ;; Another repository is another screen: what this buffer was saying is
      ;; not about the one it is about now.
      (unless (equal vloot--only root)
        (vloot--cancel)
        (setq vloot--repositories nil))
      (setq vloot--only root)
      (vloot--only-fill root)
      (vloot--render))
    (pop-to-buffer buffer)))

(provide 'vloot)

;;; vloot.el ends here
