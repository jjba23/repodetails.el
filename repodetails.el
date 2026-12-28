;;; repodetails.el --- Every repository, as onefetch describes it  -*- lexical-binding: t -*-

;; SPDX-License-Identifier: MIT
;; Copyright © Josep Bigorra <jjbigorra@gmail.com>

;; Author: Josep Bigorra <jjbigorra@gmail.com>
;; URL: https://github.com/jjba23/repodetails.el
;; Version: 0.4.0
;; Keywords: tools, git, repositories, onefetch
;; Package-Requires: ((emacs "29.1"))

;;; Commentary:

;; A fleet of checkouts, and this is every repository of
;; `repodetails-directories' in one buffer: a block per repository, in the
;; order of their names or of the last change.
;;
;; A block says what a repository has become -- the languages it is written in
;; and how much of each, the people who wrote it, when it started, its last
;; change, its commits, the files that churn, its lines of code, its size, its
;; licence and the URL it came from, beside a piece of art for its main
;; language, drawn in that language's own colour.  It is the reading onefetch
;; gives, and it is this package's own: git says what the history holds, the
;; files on disk say what the languages are, and the block is drawn with
;; faces.  There is no program to install and nothing to keep in step with a
;; tool's idea of a colour.
;;
;; What that costs is time, and the screen does not wait for it.  The window
;; opens at once: one process walks the directories and asks git which commit
;; each checkout is at, the histories are read by git, one process per
;; repository, `repodetails-parallelism' of them at a time, and the blocks are
;; drawn as the answers arrive.  What was described in this session is
;; remembered, so opening the screen again is instant, and `g' asks again.
;;
;; The keys are the ones the screen is read with: `n' and `p' walk the
;; repositories, `TAB' folds the block point is in, `RET' opens it in Magit,
;; `o' in Dired, `b' in a browser, `s' changes the order, `f' shows only the
;; repositories whose name matches, and `m' is what a block shows -- the art,
;; the palette, how many authors and languages, which fields to leave out.
;;
;; The fleet is not the only thing it draws.  `repodetails-project' asks about
;; one repository -- the project of the buffer it is called in, a block of the
;; fleet's screen, or a checkout picked from a prompt -- and draws the same
;; block, with the same mode and the same keys, in a buffer named after it.
;; What the fleet's reading would have said of it is one git call here, so
;; there is nothing to walk; the description is the one the fleet keeps, by
;; directory, commit and settings, so a repository described on either screen
;; is on the other at once.

;;; Code:

;; `transient' is read for its macros when this file is compiled, and asked for
;; when the menu is opened rather than when the file is read: the menu is a
;; thing pressed at a screen, so a screen is also the latest moment it can be
;; needed.  The declarations are what its macro expands into.
(eval-when-compile (require 'transient))
(declare-function transient--set-layout "transient" (&rest args))
(declare-function transient-prefix "transient" (&rest args))
(declare-function transient-setup "transient" (&rest args))
(declare-function repodetails-menu "repodetails" (&rest args))
(declare-function magit-status "magit" (&optional directory))
(require 'cl-lib)
(require 'project)
(require 'seq)
(require 'subr-x)

(defconst repodetails-version "0.4.0"
  "The version of this package.")

(defgroup repodetails nil
  "Every repository of mine, as onefetch describes it."
  :group 'tools
  :prefix "repodetails-")

;;;
;;; ====== The settings ======
;;;

(defcustom repodetails-directories '("~/Hacking")
  "The directories whose repositories the screen shows.

Each one is read one level down, which is where checkouts live: a `.git'
found by walking a whole tree is a submodule's or a cache's.  A directory
that is not there is passed over, so a list of this machine's own places is
still a list on another machine."
  :type '(repeat directory)
  :group 'repodetails)

(defconst repodetails--all-fields
  '(project description head pending version created languages dependencies
            authors last-change contributors url commits churn lines-of-code size
            license)
  "Every field a block can show, in the order one is asked for them.")

(defcustom repodetails-fields repodetails--all-fields
  "The fields a block of the screen shows, in the order it shows them.

A field that is not in this list is a field the screen leaves out, and the
order of the list is the order a block puts them in.  `m' changes them while
the screen is looked at."
  :type '(repeat (choice (const project) (const description) (const head)
                         (const pending) (const version) (const created)
                         (const languages) (const dependencies)
                         (const authors) (const last-change)
                         (const contributors) (const url) (const commits)
                         (const churn) (const lines-of-code) (const size)
                         (const license)))
  :group 'repodetails)

(defcustom repodetails-number-of-authors 3
  "How many of a repository's authors a block names.

The authors are counted over the whole history and the ones named are the
ones with the most commits; `m' changes the number while the screen is
looked at."
  :type 'integer
  :group 'repodetails)

(defcustom repodetails-number-of-languages 6
  "How many of a repository's languages a block names.

The languages are counted by the lines of code in them and the ones named
are the largest; `m' changes the number while the screen is looked at."
  :type 'integer
  :group 'repodetails)

(defcustom repodetails-number-of-file-churns 3
  "How many of a repository's files that churn a block names."
  :type 'integer
  :group 'repodetails)

(defcustom repodetails-churn-commits 500
  "How many of the newest commits the churn of a repository is counted over.

What churn says is what is being worked on, so the commits read are the ones
from HEAD back; a file changed in a thousand commits three years ago has not
been worked on since.  The number read is the one the screen prints beside
the field: `Churn (500)'."
  :type 'integer
  :group 'repodetails)

(defcustom repodetails-show-art t
  "Whether a block is drawn beside the art of its main language."
  :type 'boolean
  :group 'repodetails)

(defcustom repodetails-show-palette t
  "Whether the languages of a block are also drawn as a bar of their colours."
  :type 'boolean
  :group 'repodetails)

(defcustom repodetails-iso-time nil
  "Whether the dates of a block are written as ISO 8601 rather than as `ago'."
  :type 'boolean
  :group 'repodetails)

(defcustom repodetails-show-email nil
  "Whether an author is named with the address of their commits."
  :type 'boolean
  :group 'repodetails)

(defcustom repodetails-skip-bots nil
  "Whether commits whose author is a bot are left out of the counting."
  :type 'boolean
  :group 'repodetails)

(defcustom repodetails-skip-merges nil
  "Whether merge commits are left out of the counting."
  :type 'boolean
  :group 'repodetails)

(defcustom repodetails-include-hidden nil
  "Whether hidden files and directories are counted."
  :type 'boolean
  :group 'repodetails)

(defcustom repodetails-exclude nil
  "Regexps of the files and directories a block does not count.

A file whose name matches one of these is left out of the languages, the
lines of code and the size -- a directory of vendored sources, a generated
file."
  :type '(repeat regexp)
  :group 'repodetails)

(defcustom repodetails-order 'name
  "The order the repositories are shown in: `name' or `recent'.

`recent' is by the date of the last commit, newest first, which is what
says what one has been working on; a repository with no commit yet has no
date and comes last.  `s' in the screen changes this."
  :type '(choice (const :tag "By name" name)
                 (const :tag "By last change, newest first" recent))
  :group 'repodetails)

(defcustom repodetails-parallelism 4
  "How many repositories are described at once.

A repository's history is read by a git of its own and its files are counted,
so the cost is real and most of it is one process at a time; four is enough
to fill the screen while it is read, and few enough that a checkout with a
million commits is not competing with itself for every core."
  :type 'integer
  :group 'repodetails)

(defcustom repodetails-buffer-name "*repodetails*"
  "The buffer the screen is shown in."
  :type 'string
  :group 'repodetails)

(defcustom repodetails-project-buffer-name "*repodetails: %s*"
  "The buffer one repository is shown in, named after it.

The name is a `format' string and the repository's name is what fills it, so
that two repositories asked about in one session are two buffers -- and one
of them being asked about again does not empty the other."
  :type 'string
  :group 'repodetails)

(defcustom repodetails-ssh-config "~/.ssh/config"
  "The ssh configuration that says which machine a host alias stands for."
  :type 'file
  :group 'repodetails)

;;;
;;; ====== The languages ======
;;;
;;; A language is what a file is counted as and what it is drawn with: the
;;; colour of its chip and of its art, the marker that begins a comment line
;;; -- which is what keeps a comment out of the lines of code -- and the
;;; letters its art is written in.  The list is the languages worth knowing by
;;; sight rather than every language there is: a file whose language is not
;;; here is counted in the size and in nothing else.

(defconst repodetails--languages
  '((:name "Emacs Lisp" :extensions ("el") :color "#C065DB" :comment ";" :art "EL")
    (:name "Scheme" :extensions ("scm" "ss" "sld") :color "#1E4AEC" :comment ";"
           :art "SCM")
    (:name "Common Lisp" :extensions ("lisp" "lsp" "cl" "asd") :color "#3FB68B"
           :comment ";" :art "CL")
    (:name "Clojure" :extensions ("clj" "cljs" "cljc" "edn") :color "#DB5855"
           :comment ";" :art "CLJ")
    (:name "Python" :extensions ("py" "pyi") :color "#3572A5" :comment "#" :art "PY")
    (:name "Rust" :extensions ("rs") :color "#DEA584" :comment "//" :art "RS")
    (:name "JavaScript" :extensions ("js" "mjs" "cjs" "jsx") :color "#F1E05A"
           :comment "//" :art "JS")
    (:name "TypeScript" :extensions ("ts" "tsx") :color "#3178C6" :comment "//"
           :art "TS")
    (:name "Go" :extensions ("go") :color "#00ADD8" :comment "//" :art "GO")
    (:name "C" :extensions ("c" "h") :color "#555555" :comment "//" :art "C")
    (:name "C++" :extensions ("cpp" "cc" "cxx" "hpp" "hh") :color "#F34B7D"
           :comment "//" :art "CPP")
    (:name "Java" :extensions ("java") :color "#B07219" :comment "//" :art "JV")
    (:name "Ruby" :extensions ("rb" "rake" "gemspec") :color "#701516" :comment "#"
           :art "RB")
    (:name "Shell" :extensions ("sh" "bash" "zsh") :color "#89E051" :comment "#"
           :art "SH")
    (:name "Lua" :extensions ("lua") :color "#000080" :comment "--" :art "LUA")
    (:name "Haskell" :extensions ("hs" "lhs") :color "#5E5086" :comment "--"
           :art "HS")
    (:name "OCaml" :extensions ("ml" "mli") :color "#EF7A08" :comment "(*" :art "ML")
    (:name "Elixir" :extensions ("ex" "exs") :color "#6E4A7E" :comment "#" :art "EX")
    (:name "Erlang" :extensions ("erl" "hrl") :color "#B83998" :comment "%"
           :art "ERL")
    (:name "PHP" :extensions ("php") :color "#4F5D95" :comment "//" :art "PHP")
    (:name "Perl" :extensions ("pl" "pm") :color "#0298C3" :comment "#" :art "PL")
    (:name "R" :extensions ("r") :color "#198CE7" :comment "#" :art "R")
    (:name "Scala" :extensions ("scala" "sc") :color "#C22D40" :comment "//"
           :art "SC")
    (:name "Swift" :extensions ("swift") :color "#F05138" :comment "//" :art "SW")
    (:name "Kotlin" :extensions ("kt" "kts") :color "#A97BFF" :comment "//"
           :art "KT")
    (:name "Zig" :extensions ("zig") :color "#EC915C" :comment "//" :art "ZIG")
    (:name "Nix" :extensions ("nix") :color "#7E7EFF" :comment "#" :art "NIX")
    (:name "TeX" :extensions ("tex" "sty" "cls") :color "#3D6117" :comment "%"
           :art "TEX")
    (:name "SQL" :extensions ("sql") :color "#E38C00" :comment "--" :art "SQL")
    (:name "Vim script" :extensions ("vim") :color "#199F4B" :comment "\"" :art "VIM")
    (:name "Assembly" :extensions ("asm" "s") :color "#6E4C13" :comment ";" :art "ASM")
    (:name "Makefile" :extensions ("mk") :files ("Makefile" "makefile"
                                                 "GNUmakefile")
           :color "#427819" :comment "#" :art "MK")
    (:name "Dockerfile" :files ("Dockerfile") :color "#384D54" :comment "#"
           :art "DK")
    (:name "CMake" :extensions ("cmake") :files ("CMakeLists.txt") :color "#DA3434"
           :comment "#" :art "CM")
    (:name "HTML" :extensions ("html" "htm") :color "#E34C26" :art "HTML")
    (:name "CSS" :extensions ("css") :color "#563D7C" :comment "/*" :art "CSS")
    (:name "SCSS" :extensions ("scss" "sass") :color "#C6538C" :comment "//"
           :art "SCSS")
    (:name "XML" :extensions ("xml" "xsl" "xsd") :color "#0060AC" :art "XML")
    (:name "SVG" :extensions ("svg") :color "#FF9900" :art "SVG"))
  "The languages a block counts, and what it draws them with.

Each one is a plist: :name, the :extensions and the whole :files a file of
it has, the :color its chip and its art are drawn in, the :comment marker a
comment line begins with and the :art letters its art is written as.")

(defconst repodetails--language-by-extension
  (let ((table (make-hash-table :test #'equal)))
    (dolist (language repodetails--languages)
      (dolist (extension (plist-get language :extensions))
        (puthash extension language table)))
    table)
  "The language of a file, by the extension of its name.")

(defconst repodetails--language-by-file
  (let ((table (make-hash-table :test #'equal)))
    (dolist (language repodetails--languages)
      (dolist (name (plist-get language :files))
        (puthash name language table)))
    table)
  "The language of a file, by its whole name.")

(defconst repodetails--language-by-title
  (let ((table (make-hash-table :test #'equal)))
    (dolist (language repodetails--languages)
      (puthash (plist-get language :name) language table))
    table)
  "The language of a file, by the name a block calls it.")

(defconst repodetails--font
  '(("A" . (" ███ " "█   █" "█████" "█   █" "█   █"))
    ("B" . ("████ " "█   █" "████ " "█   █" "████ "))
    ("C" . (" ████" "█    " "█    " "█    " " ████"))
    ("D" . ("████ " "█   █" "█   █" "█   █" "████ "))
    ("E" . ("█████" "█    " "████ " "█    " "█████"))
    ("F" . ("█████" "█    " "████ " "█    " "█    "))
    ("G" . (" ████" "█    " "█  ██" "█   █" " ████"))
    ("H" . ("█   █" "█   █" "█████" "█   █" "█   █"))
    ("I" . ("█████" "  █  " "  █  " "  █  " "█████"))
    ("J" . ("  ███" "    █" "    █" "█   █" " ███ "))
    ("K" . ("█   █" "█  █ " "███  " "█  █ " "█   █"))
    ("L" . ("█    " "█    " "█    " "█    " "█████"))
    ("M" . ("█   █" "██ ██" "█ █ █" "█   █" "█   █"))
    ("N" . ("█   █" "██  █" "█ █ █" "█  ██" "█   █"))
    ("O" . (" ███ " "█   █" "█   █" "█   █" " ███ "))
    ("P" . ("████ " "█   █" "████ " "█    " "█    "))
    ("Q" . (" ███ " "█   █" "█   █" "█  ██" " ████"))
    ("R" . ("████ " "█   █" "████ " "█  █ " "█   █"))
    ("S" . (" ████" "█    " " ███ " "    █" "████ "))
    ("T" . ("█████" "  █  " "  █  " "  █  " "  █  "))
    ("U" . ("█   █" "█   █" "█   █" "█   █" " ███ "))
    ("V" . ("█   █" "█   █" "█   █" " █ █ " "  █  "))
    ("W" . ("█   █" "█   █" "█ █ █" "██ ██" "█   █"))
    ("X" . ("█   █" " █ █ " "  █  " " █ █ " "█   █"))
    ("Y" . ("█   █" " █ █ " "  █  " "  █  " "  █  "))
    ("Z" . ("█████" "   █ " "  █  " " █   " "█████")))
  "The letters art is written with, five rows and five columns each.")

(defconst repodetails--license-files
  '("LICENSE" "LICENSE.md" "LICENSE.txt" "LICENCE" "LICENCE.md" "COPYING"
    "COPYING.md")
  "The files a repository's licence is read from, in the order they are read.")

;;;
;;; ====== What the screen is made of ======
;;;
;;; The screen is a list of repositories -- each a plist of what is known
;;; about it -- and drawing it is a function of that list.  Reading the
;;; directories, describing a repository, folding a block, filtering and
;;; changing the order are all the same operation: the value changes and the
;;; screen is drawn again.  What that buys is that there is one place where the
;;; buffer and the state can disagree, and it is this one.

(defvar-local repodetails--repositories nil
              "The repositories of the screen, in the order it shows them.

A repository is a plist: :name, :directory, :head (the commit it is at),
:time (when that was, in seconds), :status (`pending', `running', `done' or
`failed'), :text (what its block says, drawn with faces, or nil while it is
still being described) and :folded.")

(defvar-local repodetails--queue nil
              "The directories of the repositories waiting to be asked about.")

(defvar-local repodetails--reader nil
              "The process reading the directories, or nil when none is doing it.")

(defvar-local repodetails--running nil
              "The processes reading histories that this buffer is waiting for.")

(defvar-local repodetails--filter nil
              "The regexp a repository's name has to match to be shown, or nil.")

(defvar-local repodetails--only nil
              "The one directory this screen is about, or nil when it is the fleet.

The screen of one repository is the fleet's screen with one repository in
it: the same mode, the same keys, the same drawing.  What this says is what
`g' asks again, what the header names, and which of the keys are worth
offering -- there is no order to change and nothing to filter.")

(defvar-local repodetails--blocks nil
              "Where each block of the screen is, as (DIRECTORY START END).

Every drawing makes this list again.  It is what says where point may go
back to when the screen is drawn under it, and where the blocks begin, which
is what walking them is.")

(defun repodetails--repository (directory)
  "Return what this buffer knows about DIRECTORY, or nil."
  (seq-find (lambda (repository) (equal (plist-get repository :directory) directory))
            repodetails--repositories))

(defun repodetails--with (repository properties)
  "Return REPOSITORY, a copy of it, with the plist PROPERTIES set in it."
  (let ((copy (copy-sequence repository))
        (rest properties))
    (while rest
      (setq copy (plist-put copy (car rest) (cadr rest))
            rest (cddr rest)))
    copy))

(defun repodetails--update (directory &rest properties)
  "Set the repository of DIRECTORY from PROPERTIES, a plist."
  (setq repodetails--repositories
        (mapcar (lambda (repository)
                  (if (equal (plist-get repository :directory) directory)
                    (repodetails--with repository properties)
                    repository))
                repodetails--repositories)))

;;;
;;; ====== Which repositories ======
;;;

(defun repodetails--git-output (directory &rest arguments)
  "Return the whole output of `git' run in DIRECTORY with ARGUMENTS, or nil.

The output is what the command wrote and nothing else: a call that fails
-- a repository with no commit in it, a directory that is not one -- is nil
rather than an error, because a screen of fifty-three repositories is not
the place for one of them to stop the rest."
  (with-temp-buffer
    (let ((default-directory (file-name-as-directory (expand-file-name directory)))
          (coding-system-for-read 'utf-8-unix))
      (when (eql 0 (apply #'call-process "git" nil t nil arguments))
        (buffer-string)))))

(defun repodetails--git (directory &rest arguments)
  "Return what `git' wrote in DIRECTORY, trimmed, or nil.

ARGUMENTS are the ones `repodetails--git-output' takes, and the output is
what it gave with the whitespace around it taken off, which is what a single
answer -- a URL, a commit, a root -- is read as."
  (when-let* ((output (apply #'repodetails--git-output directory arguments)))
             (string-trim output)))

(defun repodetails--head (directory)
  "Return (COMMIT . SECONDS) of DIRECTORY's HEAD, or nil when it has none.

A repository that was created and never committed to has a HEAD that names
a branch that is not there.  It is still a repository, and the screen shows
it without a date rather than not at all."
  (when-let* ((output (repodetails--git directory "log" "-1" "--format=%H %ct")))
             (when (string-match "\\`\\([0-9a-f]+\\) \\([0-9]+\\)\\'" output)
               (cons (match-string 1 output) (string-to-number (match-string 2 output))))))

(defun repodetails--roots ()
  "Return the directories of `repodetails-directories' that are there.

A directory that is not there is passed over rather than refused, so that a
list naming this machine's own places is still a list on another machine."
  (seq-filter #'file-directory-p (mapcar #'expand-file-name repodetails-directories)))

(defun repodetails--checkouts ()
  "Return the checkouts of `repodetails-directories', one level down.

It is the directories the reading would find and nothing else -- a `.git'
that is a directory or the file a worktree keeps -- so that a prompt offers
what has a description to show rather than every folder beside it."
  (let ((checkouts nil))
    (dolist (root (repodetails--roots))
      (dolist (directory (directory-files root t "\\`[^.]" t))
        (when (and (file-directory-p directory)
                   (file-exists-p (expand-file-name ".git" directory)))
          (push (file-name-as-directory directory) checkouts))))
    (nreverse checkouts)))

(defun repodetails--toplevel (directory)
  "Return the root of the repository DIRECTORY is in, or nil.

A block describes a checkout, so what is described is the root and not a
directory somewhere inside one; and a directory that is not in a repository
at all has nothing to describe."
  (when (file-directory-p directory)
    (when-let* ((output (repodetails--git directory "rev-parse" "--show-toplevel")))
               (file-name-as-directory (expand-file-name output)))))

(defun repodetails--project-directory ()
  "Return the repository `repodetails-project' is asked about by default.

What point is looking at, when that is a repository: the block of the
fleet's screen it is pressed in, or the project of the buffer.  Otherwise
one of the checkouts of `repodetails-directories', picked from a prompt --
nothing that is not a repository is offered, because a directory that is not
one has no description to show."
  (or (when (derived-mode-p 'repodetails-mode)
        (plist-get (repodetails--repository-at-point) :directory))
      (when-let* ((project (project-current))
                  (root (repodetails--toplevel (project-root project))))
                 root)
      (when-let* ((checkouts (repodetails--checkouts)))
                 (completing-read "Repository: " checkouts nil t))
      (user-error "No repository to describe: point is not in one, and nothing under %s is"
                  (mapconcat #'abbreviate-file-name repodetails-directories ", "))))

(defconst repodetails--read-script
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

(defun repodetails--split-records (text)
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

(defun repodetails--read ()
  "Start reading the repositories of `repodetails-directories'.

The reading is a process of its own, so that nothing is waited for: the
screen is drawn at once, and each repository is added to it -- and asked
about -- as it is found.  That is also what a refresh is: what the screen
already says of a repository is kept until the new answer arrives."
  (repodetails--stop-reading)
  (unless (executable-find "git")
    (user-error "Git is not installed, so there are no repositories to read"))
  (let* ((buffer (current-buffer))
         (pending "")
         (seen nil)
         (process (make-process
                   :name "repodetails read"
                   :command (append (list "sh" "-c" repodetails--read-script
                                          "repodetails")
                                    (repodetails--roots))
                   :connection-type 'pipe
                   :noquery t
                   :coding 'utf-8-unix
                   :filter (lambda (_process text)
                             (let* ((answer (repodetails--split-records
                                             (concat pending text)))
                                    (records (car answer)))
                               (setq pending (cdr answer))
                               (when (and records (buffer-live-p buffer))
                                 (with-current-buffer buffer
                                   (dolist (record records)
                                     (push (car record) seen)
                                     (repodetails--found (car record) (cdr record))
                                     (repodetails--pump))
                                   (when (get-buffer-window buffer)
                                     (repodetails--render))))))
                   :sentinel (lambda (process _event)
                               (when (and (memq (process-status process) '(exit signal))
                                          (buffer-live-p buffer))
                                 (with-current-buffer buffer
                                   (setq repodetails--reader nil)
                                   ;; A repository that is not there any more
                                   ;; is not on the screen any more -- unless
                                   ;; the reading was given up on, in which case
                                   ;; what it did not reach is still there.
                                   (unless (process-get process 'repodetails-cancelled)
                                     (setq repodetails--repositories
                                           (seq-filter
                                            (lambda (repository)
                                              (member (plist-get repository :directory)
                                                      seen))
                                            repodetails--repositories)))
                                   (repodetails--render)))))))
    (setq repodetails--reader process)
    process))

(defun repodetails--stop-reading ()
  "Stop the process that is reading the repositories, when there is one."
  (let ((process repodetails--reader))
    (when (process-live-p process)
      (process-put process 'repodetails-cancelled t)
      (delete-process process)))
  (setq repodetails--reader nil))

(defun repodetails--found (directory revision)
  "Add DIRECTORY, found at REVISION, to the screen to be described.

REVISION is what git said about it -- the commit and when that was, or
nothing at all for a repository that has no commit.  What the screen already
said of that repository is kept: a refresh should not make the screen go
blank, and a block a reader folded should stay folded."
  (let* ((directory (file-name-as-directory directory))
         (fields (split-string revision " " t))
         (old (repodetails--repository directory))
         (repository
          (repodetails--with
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
    (setq repodetails--repositories
          (repodetails--in-order
           (append (seq-remove (lambda (one) (equal (plist-get one :directory) directory))
                               repodetails--repositories)
                   (list repository))))
    (repodetails--ask repository)))

(defun repodetails--in-order (repositories)
  "Return REPOSITORIES in the order `repodetails-order' asks for."
  (if (eq repodetails-order 'recent)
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
;;; ====== Reading a repository ======
;;;
;;; What a repository is: what its manifest says, what its files are written
;;; in, what its history holds.  Every answer is git's or a file's, and they
;;; are put in one plist that the drawing of a block is a function of.

(defun repodetails--short-name (directory)
  "Return the name of DIRECTORY, as the screen says it."
  (file-name-nondirectory (directory-file-name directory)))

(defun repodetails--slurp (file)
  "Return the whole of FILE, as a string."
  (with-temp-buffer
    (insert-file-contents file)
    (buffer-string)))

(defun repodetails--matching-lines (text regexp)
  "Return how many lines of TEXT match REGEXP."
  (let ((count 0))
    (dolist (line (split-string text "\n" t))
      (when (string-match-p regexp line)
        (setq count (1+ count))))
    count))

;;; ---- What the files are written in ----

(defun repodetails--repository-files (directory)
  "Return the files of DIRECTORY that git knows, as relative names.

A file git tracks and a file git does not ignore are both what a checkout
holds, and a file it ignores is not: the answer is `git ls-files', which is
the list a build would see."
  (when-let* ((output (repodetails--git-output directory "ls-files" "-z" "--cached"
                                               "--others" "--exclude-standard")))
             (split-string output "\0" t)))

(defun repodetails--hidden-p (relative)
  "Return non-nil when a part of RELATIVE is hidden.

A name beginning with a dot is a directory of caches, of configurations and
of what the editor keeps, and what a repository is written in is not there
unless one asks for it."
  (seq-some (lambda (part) (string-prefix-p "." part))
            (split-string relative "/")))

(defun repodetails--excluded-p (relative)
  "Return non-nil when RELATIVE matches one of `repodetails-exclude'."
  (seq-some (lambda (pattern) (string-match-p pattern relative)) repodetails-exclude))

(defun repodetails--counted-file-p (relative)
  "Return non-nil when a block counts RELATIVE."
  (and (or repodetails-include-hidden (not (repodetails--hidden-p relative)))
       (not (repodetails--excluded-p relative))))

(defun repodetails--language-of (relative)
  "Return the language of RELATIVE, or nil when it is not one this reads."
  (or (gethash (file-name-nondirectory relative) repodetails--language-by-file)
      (when-let* ((extension (file-name-extension relative)))
                 (gethash (downcase extension) repodetails--language-by-extension))))

(defun repodetails--lines-of-code (file comment)
  "Return how many lines of code FILE has, whose COMMENT begins a comment.

A line is a line of code when it is not empty and does not begin with the
marker a comment of its language begins with.  A file with a NUL in it is
not a file of text and has none."
  (with-temp-buffer
    (set-buffer-multibyte nil)
    (insert-file-contents-literally file)
    (goto-char (point-min))
    (if (search-forward "\0" nil t)
      0
      (let ((lines 0))
        (goto-char (point-min))
        (while (not (eobp))
          (skip-chars-forward " \t\r")
          (unless (or (eolp) (and comment (looking-at (regexp-quote comment))))
            (setq lines (1+ lines)))
          (forward-line 1))
        lines))))

(defun repodetails--survey (directory)
  "Return what DIRECTORY's files are: its languages, lines, size and count.

The answer is a plist of :languages, a list of (NAME LINES COLOR) with the
language with the most lines first, :lines what they add up to, :size the
bytes of the files counted and :files how many they are."
  (let ((counts (make-hash-table :test #'equal))
        (lines 0)
        (size 0)
        (files 0))
    (dolist (relative (repodetails--repository-files directory))
      (when (repodetails--counted-file-p relative)
        (let ((path (expand-file-name relative directory)))
          (when (file-regular-p path)
            (setq files (1+ files)
                  size (+ size (or (nth 7 (file-attributes path)) 0)))
            (when-let* ((language (repodetails--language-of relative)))
                       (let ((counted (repodetails--lines-of-code
                                       path (plist-get language :comment))))
                         (when (> counted 0)
                           (let ((name (plist-get language :name)))
                             (puthash name (+ counted (or (gethash name counts) 0))
                                      counts)
                             (setq lines (+ lines counted))))))))))
    (list :languages
          (mapcar (lambda (entry)
                    (let ((language (gethash (car entry) repodetails--language-by-title)))
                      (list (car entry) (cdr entry) (plist-get language :color))))
                  (sort (mapcar (lambda (name) (cons name (gethash name counts)))
                                (hash-table-keys counts))
                        (lambda (one two)
                          (if (/= (cdr one) (cdr two))
                            (> (cdr one) (cdr two))
                            (string< (car one) (car two))))))
          :lines lines
          :size size
          :files files)))

;;; ---- What the manifests say ----

(defun repodetails--tags (directory)
  "Return the tags of DIRECTORY, as a list of names."
  (split-string (or (repodetails--git directory "tag" "--list") "") "\n" t))

(defun repodetails--project-line (directory)
  "Return the name of DIRECTORY, with the tags that have named it."
  (let ((tags (length (repodetails--tags directory))))
    (if (> tags 0)
      (format "%s (%d %s)" (repodetails--short-name directory) tags
              (if (= tags 1) "tag" "tags"))
      (repodetails--short-name directory))))

(defun repodetails--json-string (table key)
  "Return what TABLE, a JSON object, gives KEY, when it is a string."
  (let ((value (and (hash-table-p table) (gethash key table))))
    (and (stringp value) value)))

(defun repodetails--manifest-json (directory name manager)
  "Return what DIRECTORY's NAME, a JSON manifest, says, or nil.

MANAGER is what the manifest's package manager is called."
  (let ((file (expand-file-name name directory)))
    (when (file-readable-p file)
      (ignore-errors
        (let ((data (json-parse-string (repodetails--slurp file) :object-type 'hash-table)))
          (list :description (repodetails--json-string data "description")
                :version (repodetails--json-string data "version")
                :dependencies (let ((deps (gethash "dependencies" data)))
                                (and (hash-table-p deps) (hash-table-count deps)))
                :package-manager manager))))))

(defun repodetails--toml-value (text key)
  "Return the string TEXT, a TOML document, gives KEY, or nil."
  (when (string-match
         (concat "^[ \t]*" (regexp-quote key) "[ \t]*=[ \t]*\"\\([^\"]*\\)\"")
         text)
    (match-string 1 text)))

(defun repodetails--toml-dependencies (text)
  "Return how many dependencies TEXT, a TOML document, names.

The section read is the first one named `dependencies' or ending in
`.dependencies' -- of a crate, of a workspace, of a poem -- because that is
where a manifest of this shape keeps the packages it depends on."
  (when (string-match
         "^[ \t]*\\[\\(?:[A-Za-z0-9_-]+\\.\\)*dependencies\\]" text)
    (let* ((start (match-end 0))
           (end (or (string-match "^[ \t]*\\[" text start) (length text))))
      (repodetails--matching-lines (substring text start end)
                                   "^[ \t]*[A-Za-z0-9_.-]+[ \t]*="))))

(defun repodetails--manifest-toml (directory name manager)
  "Return what DIRECTORY's NAME, a TOML manifest, says, or nil.

MANAGER is what the manifest's package manager is called."
  (let ((file (expand-file-name name directory)))
    (when (file-readable-p file)
      (let ((text (repodetails--slurp file)))
        (list :description (repodetails--toml-value text "description")
              :version (repodetails--toml-value text "version")
              :dependencies (repodetails--toml-dependencies text)
              :package-manager manager)))))

(defun repodetails--elisp-file (directory)
  "Return the Emacs Lisp file at the root of DIRECTORY that describes it.

The file named after the directory is the package's own when there is one;
another file beside it is read when there is not."
  (let ((own (expand-file-name (concat (repodetails--short-name directory) ".el")
                               directory)))
    (if (file-readable-p own)
      own
      (car (directory-files directory t "\\`[^.].*\\.el\\'" t)))))

(defun repodetails--elisp-description (text name)
  "Return the description TEXT, an Emacs Lisp file called NAME, gives itself."
  (when (string-match
         (concat "\\`;;;[ \t]*" (regexp-quote name) "[ \t]*---[ \t]*\\(.*\\)$")
         text)
    (let ((description (string-trim (car (split-string (match-string 1 text) "-\\*-")))))
      (unless (string-empty-p description) description))))

(defun repodetails--elisp-version (text)
  "Return the version TEXT, an Emacs Lisp file, names, or nil."
  (when (string-match "^;;+[ \t]*Version:[ \t]+\\([^ \t\r\n]+\\)" text)
    (match-string 1 text)))

(defun repodetails--elisp-dependencies (text)
  "Return how many packages TEXT, an Emacs Lisp file, requires."
  (when (string-match "^;;+[ \t]*Package-Requires:[ \t]*\\((.+)\\)[ \t]*$" text)
    (condition-case nil
      (length (car (read-from-string (match-string 1 text))))
      (error nil))))

(defun repodetails--manifest-elisp (directory)
  "Return what the Emacs Lisp file of DIRECTORY says of the package, or nil."
  (when-let* ((file (repodetails--elisp-file directory)))
             (let ((text (repodetails--slurp file)))
               (list :description (repodetails--elisp-description
                                   text (file-name-nondirectory file))
                     :version (repodetails--elisp-version text)
                     :dependencies (repodetails--elisp-dependencies text)
                     :package-manager "Elisp"))))

(defun repodetails--manifest-go (directory)
  "Return what DIRECTORY's `go.mod' says of it, or nil."
  (let ((file (expand-file-name "go.mod" directory)))
    (when (file-readable-p file)
      (let* ((text (repodetails--slurp file))
             (block (when (string-match "^require[ \t]*(" text)
                      (let ((end (or (string-match "^)" text (match-end 0))
                                     (length text))))
                        (length (split-string (substring text (match-end 0) end)
                                              "\n" t)))))
             (single (when (string-match-p "^require[ \t]+[^ (]" text) 1)))
        (list :dependencies (+ (or block 0) (or single 0))
              :package-manager "Go")))))

(defun repodetails--manifest-gem (directory)
  "Return what DIRECTORY's `Gemfile' says of it, or nil."
  (let ((file (expand-file-name "Gemfile" directory)))
    (when (file-readable-p file)
      (list :dependencies (repodetails--matching-lines (repodetails--slurp file)
                                                       "^[ \t]*gem[ \t]+")
            :package-manager "Gem"))))

(defun repodetails--manifest-requirements (directory)
  "Return what DIRECTORY's `requirements.txt' says of it, or nil."
  (let ((file (expand-file-name "requirements.txt" directory)))
    (when (file-readable-p file)
      (let ((count 0))
        (dolist (line (split-string (repodetails--slurp file) "\n" t))
          (unless (string-match-p "\\`[ \t]*\\(?:#\\|$\\)" line)
            (setq count (1+ count))))
        (list :dependencies count :package-manager "Pip")))))

(defun repodetails--manifest (directory)
  "Return what DIRECTORY's manifest says of it, as a plist.

The plist is :description, :version, :dependencies and :package-manager,
each nil when the manifest does not say it.  The manifest read is the first
of the ones this knows: `package.json', `Cargo.toml', `pyproject.toml',
`composer.json', an Emacs Lisp file at the root, `go.mod', `Gemfile' and
`requirements.txt'."
  (or (repodetails--manifest-json directory "package.json" "Npm")
      (repodetails--manifest-toml directory "Cargo.toml" "Cargo")
      (repodetails--manifest-toml directory "pyproject.toml" "Pip")
      (repodetails--manifest-json directory "composer.json" "Composer")
      (repodetails--manifest-elisp directory)
      (repodetails--manifest-go directory)
      (repodetails--manifest-gem directory)
      (repodetails--manifest-requirements directory)))

(defun repodetails--prose-line (line)
  "Return LINE as a description, or nil when it is not prose.

A heading, a keyword, a badge, a table and a rule are not what a repository
is; a line of words is."
  (let ((trimmed (string-trim line)))
    (when (and (> (length trimmed) 8)
               (not (string-match-p "\\`[#*=|<>\\[!.:/;`~-]" trimmed))
               (string-match-p "[[:alpha:]]" trimmed))
      trimmed)))

(defun repodetails--readme-description (directory)
  "Return what DIRECTORY's readme says of it, in its first paragraph."
  (when-let* ((file (seq-some (lambda (name)
                                (let ((path (expand-file-name name directory)))
                                  (and (file-readable-p path) path)))
                              '("README.org" "README.md" "README.rst" "README.txt"
                                "README")))
              (name (repodetails--short-name directory))
              (text (repodetails--slurp file)))
             (or (when (string-match
                        "^#\\+[Ss][Uu][Bb][Tt][Ii][Tt][Ll][Ee]:[ \t]*\\(.+\\)$" text)
                   (string-trim (match-string 1 text)))
                 (seq-some (lambda (line)
                             (let ((prose (repodetails--prose-line line)))
                               (and prose (not (equal (downcase prose) (downcase name)))
                                    prose)))
                           (seq-take (split-string text "\n") 40)))))

;;; ---- What it is licensed under ----

(defun repodetails--license-of (text)
  "Return the licence TEXT is the text of, as a name, or nil."
  (let ((case-fold-search t))
    (cond
      ((string-match-p "gnu affero general public license" text) "AGPL-3.0")
      ((string-match-p "gnu lesser general public license" text)
       (if (string-match-p "version 2\\.1" text) "LGPL-2.1" "LGPL-3.0"))
      ((string-match-p "gnu general public license" text)
       (if (string-match-p "version 2" text) "GPL-2.0" "GPL-3.0"))
      ((string-match-p "mozilla public license" text) "MPL-2.0")
      ((string-match-p "apache license" text) "Apache-2.0")
      ((string-match-p "mit license\\|permission is hereby granted, free of charge"
                       text)
       "MIT")
      ((string-match-p "redistribution and use in source and binary forms" text)
       (if (string-match-p "neither the name of" text) "BSD-3-Clause"
         "BSD-2-Clause"))
      ((string-match-p
        "this is free and unencumbered software released into the public domain"
        text)
       "Unlicense")
      ((string-match-p "permission to use, copy, modify, and/or distribute this software"
                       text)
       "ISC")
      (t nil))))

(defun repodetails--license-manifest (directory)
  "Return the licence DIRECTORY's manifest names, or nil."
  (or (when (file-readable-p (expand-file-name "package.json" directory))
        (ignore-errors
          (repodetails--json-string
           (json-parse-string (repodetails--slurp (expand-file-name "package.json" directory))
                              :object-type 'hash-table)
           "license")))
      (when (file-readable-p (expand-file-name "Cargo.toml" directory))
        (repodetails--toml-value (repodetails--slurp (expand-file-name "Cargo.toml" directory))
                                 "license"))
      (repodetails--license-spdx directory)))

(defun repodetails--license-spdx (directory)
  "Return the licence DIRECTORY's own source says it is under, or nil."
  (when-let* ((file (repodetails--elisp-file directory))
              (text (repodetails--slurp file)))
             (when (string-match "^;;+[ \t]*SPDX-License-Identifier:[ \t]*\\([^ \t]+\\)" text)
               (match-string 1 text))))

(defun repodetails--license (directory)
  "Return the licence DIRECTORY is under, as a name, or nil."
  (or (seq-some (lambda (name)
                  (let ((file (expand-file-name name directory)))
                    (when (file-readable-p file)
                      (repodetails--license-of (repodetails--slurp file)))))
                repodetails--license-files)
      (repodetails--license-manifest directory)))

;;; ---- What the history says ----

(defconst repodetails--history-format
  "%x1e%H%x1f%h%x1f%an%x1f%ae%x1f%ct%x1f%D"
  "The format a repository's history is read in.

A record separator begins each commit, and a unit separator divides its
fields -- the commit, its short name, its author, the author's address, when
it was made and the refs that point at it -- because a name may hold every
other character.")

(defconst repodetails--bot-regexp "(?:-|\\s)[Bb]ot$|\\[[Bb]ot\\]"
  "What the author of a commit is called when a bot made it.")

(defun repodetails--commits (history)
  "Return the commits HISTORY, git's answer, names, one plist each.

Each commit is a plist of :hash, :short, :author, :email, :time and
:decorations, in the order git gave them, the newest first."
  (when history
    (let ((commits nil))
      (dolist (record (split-string history "\x1e" t))
        (let ((fields (mapcar #'string-trim (split-string record "\x1f"))))
          (when (= 6 (length fields))
            (push (list :hash (nth 0 fields)
                        :short (nth 1 fields)
                        :author (nth 2 fields)
                        :email (nth 3 fields)
                        :time (string-to-number (nth 4 fields))
                        :decorations (nth 5 fields))
                  commits))))
      (nreverse commits))))

(defun repodetails--authors (commits)
  "Return who wrote COMMITS, as (PLIST) with :authors and :contributors.

:authors is a list of (NAME EMAIL COUNT), the most commits first, and
:contributors is how many people wrote the history at all."
  (let ((counts (make-hash-table :test #'equal))
        (keys nil))
    (dolist (commit commits)
      (let* ((name (plist-get commit :author))
             (key (cons name (plist-get commit :email))))
        (unless (and repodetails-skip-bots (string-match-p repodetails--bot-regexp name))
          (unless (gethash key counts) (push key keys))
          (puthash key (1+ (or (gethash key counts) 0)) counts))))
    (let ((authors (sort (mapcar (lambda (key)
                                   (list (car key) (cdr key) (gethash key counts)))
                                 keys)
                         (lambda (one two)
                           (if (/= (nth 2 one) (nth 2 two))
                             (> (nth 2 one) (nth 2 two))
                             (string< (nth 0 one) (nth 0 two)))))))
      (list :authors authors
            :contributors (length authors)))))

(defun repodetails--first-commit-time (commits)
  "Return when the oldest of COMMITS was made, or nil."
  (let ((times (delq nil (mapcar (lambda (commit) (plist-get commit :time)) commits))))
    (and times (apply #'min times))))

(defun repodetails--last-commit-time (commits)
  "Return when the newest of COMMITS was made, or nil."
  (let ((times (delq nil (mapcar (lambda (commit) (plist-get commit :time)) commits))))
    (and times (apply #'max times))))

(defun repodetails--head-line (commits)
  "Return the commit of COMMITS a repository is at, with the refs naming it."
  (when-let* ((head (car commits)))
             (let ((refs (delq nil
                               (mapcar (lambda (ref)
                                         (let ((name (string-remove-prefix "HEAD -> " ref)))
                                           (unless (equal name "origin/HEAD") name)))
                                       (split-string (plist-get head :decorations) ", " t)))))
               (if refs
                 (format "%s (%s)" (plist-get head :short) (string-join refs ", "))
                 (plist-get head :short)))))

(defun repodetails--churn (directory)
  "Return the files of DIRECTORY that churn, and how many commits say so.

The answer is a plist of :commits, how many of the newest commits were read,
and :files, a list of (NAME . TIMES) with the file changed in the most of
them first.  What churn says is what is being worked on, so the commits read
are the newest `repodetails-churn-commits' of them."
  (let ((output (apply #'repodetails--git-output
                       directory "log" (format "-n%d" repodetails-churn-commits)
                       "--no-renames" "--format=%x1e" "--name-only"
                       (when repodetails-skip-merges (list "--no-merges"))))
        (counts (make-hash-table :test #'equal))
        (commits 0))
    (when output
      (dolist (line (split-string output "\n" t))
        (cond ((equal line "\x1e") (setq commits (1+ commits)))
              ((not (string-empty-p line))
               (puthash line (1+ (or (gethash line counts) 0)) counts))))
      (list :commits commits
            :files (sort (mapcar (lambda (file) (cons file (gethash file counts)))
                                 (hash-table-keys counts))
                         (lambda (one two)
                           (if (/= (cdr one) (cdr two))
                             (> (cdr one) (cdr two))
                             (string< (car one) (car two)))))))))

(defun repodetails--pending (directory)
  "Return DIRECTORY's uncommitted changes as (ADDED . REMOVED), or nil.

What is counted is what `git diff' says of the working tree against HEAD:
the lines that are there and are not, which is what a checkout has that
committing it would keep."
  (when-let* ((output (repodetails--git-output directory "diff" "--numstat" "HEAD")))
             (let ((added 0)
                   (removed 0)
                   (changed nil))
               (dolist (line (split-string output "\n" t))
                 (when (string-match "\\`\\([0-9]+\\)\t\\([0-9]+\\)\t" line)
                   (setq changed t
                         added (+ added (string-to-number (match-string 1 line)))
                         removed (+ removed (string-to-number (match-string 2 line))))))
               (when changed (cons added removed)))))

(defun repodetails--description (directory history)
  "Return what DIRECTORY is, as a plist, described from HISTORY.

HISTORY is what git said about the commits of DIRECTORY, or nil for a
repository that has none yet.  Every field of the answer is one a block may
say: :project, :description, :head, :pending, :version, :created,
:languages, :dependencies, :package-manager, :authors, :contributors,
:last-change, :url, :commits, :churn, :lines, :size, :files and :license."
  (let* ((commits (repodetails--commits history))
         (people (repodetails--authors commits))
         (statistics (repodetails--survey directory))
         (manifest (repodetails--manifest directory))
         (repository (repodetails--repository directory)))
    (list :project (repodetails--project-line directory)
          :description (or (plist-get manifest :description)
                           (repodetails--readme-description directory))
          :head (repodetails--head-line commits)
          :pending (repodetails--pending directory)
          :version (plist-get manifest :version)
          :created (repodetails--first-commit-time commits)
          :languages (plist-get statistics :languages)
          :dependencies (plist-get manifest :dependencies)
          :package-manager (plist-get manifest :package-manager)
          :authors (plist-get people :authors)
          :contributors (plist-get people :contributors)
          :last-change (or (repodetails--last-commit-time commits)
                           (plist-get repository :time))
          :url (when-let* ((url (repodetails-remote-url directory)))
                          (repodetails-web-url url))
          :commits (length commits)
          :churn (repodetails--churn directory)
          :lines (plist-get statistics :lines)
          :size (plist-get statistics :size)
          :files (plist-get statistics :files)
          :license (repodetails--license directory))))

;;;
;;; ====== Describing it ======
;;;
;;; A block is a column of fields beside a piece of art, drawn with faces:
;;; the labels in the colour of the main language, the chips in each
;;; language's own, the palette as a bar of them.

(defconst repodetails--block-width 40
  "How wide the palette bar of a block is drawn, in characters.")

(defconst repodetails--plain-color "#8a8a8a"
  "The colour a block is drawn in when it has no language to take one from.")

(defun repodetails--main-color (description)
  "Return the colour the main language of DESCRIPTION is drawn in."
  (or (nth 2 (car (plist-get description :languages)))
      repodetails--plain-color))

(defun repodetails--when (time)
  "Return TIME, in seconds since the epoch, as a block says a date.

With `repodetails-iso-time' the date is written as ISO 8601; otherwise it is
said the way onefetch says a date -- `6 hours ago', `in a day'."
  (when time
    (if repodetails-iso-time
      (format-time-string "%FT%T%:z" time)
      (repodetails--ago time))))

(defun repodetails--percentage (part total)
  "Return PART of TOTAL as a percentage, to one decimal place."
  (format "%.1f %%" (if (> total 0) (* 100.0 (/ (float part) total)) 0.0)))

(defun repodetails--chip (color)
  "Return the chip of a language, drawn in COLOR."
  (propertize "●" 'face (list :foreground color)))

(defun repodetails--number (number)
  "Return NUMBER as a string, or nil when there is no number."
  (and number (number-to-string number)))

(defun repodetails--bytes (size)
  "Return SIZE bytes as a size a person reads: `108 B', `136.37 KiB'."
  (let ((units '("B" "KiB" "MiB" "GiB" "TiB"))
        (value (float size))
        (unit 0))
    (while (and (>= value 1024) (< unit (1- (length units))))
      (setq value (/ value 1024.0)
            unit (1+ unit)))
    (if (= unit 0)
      (format "%d B" size)
      (format "%.2f %s" value (nth unit units)))))

(defun repodetails--palette (languages total)
  "Return the bar that draws LANGUAGES, whose lines add up to TOTAL.

The bar is `repodetails--block-width' characters of the languages' own colours,
each language as many characters as its share of the lines, and the last one
taking what rounding leaves."
  (let ((bar "")
        (left repodetails--block-width))
    (while (and languages (> left 0))
      (let* ((language (car languages))
             (width (if (cdr languages)
                      (min left (round (* left (/ (float (nth 1 language))
                                                  (max 1 total)))))
                      left)))
        (setq bar (concat bar (propertize (make-string width ?\s)
                                          'face (list :background (nth 2 language))))
              left (- left width)
              total (- total (nth 1 language))
              languages (cdr languages))))
    bar))

(defun repodetails--big-letters (letters)
  "Return LETTERS drawn large with `repodetails--font', as five rows of text."
  (let ((glyphs (mapcar (lambda (letter)
                          (or (cdr (assoc (char-to-string letter) repodetails--font))
                              (make-list 5 "     ")))
                        (append letters nil)))
        (rows nil))
    (dotimes (row 5)
      (push (mapconcat (lambda (glyph) (nth row glyph)) glyphs " ") rows))
    (nreverse rows)))

(defun repodetails--art-letters (title)
  "Return the letters TITLE, a language, is drawn as."
  (let* ((language (gethash title repodetails--language-by-title))
         (letters (or (plist-get language :art)
                      (upcase (substring title 0 (min 2 (length title)))))))
    (substring letters 0 (min 3 (length letters)))))

(defun repodetails--art (description)
  "Return the art DESCRIPTION's main language is drawn as, one string a row."
  (when-let* ((language (car (plist-get description :languages))))
             (let ((color (nth 2 language)))
               (mapcar (lambda (row) (propertize row 'face (list :foreground color)))
                       (repodetails--big-letters
                        (repodetails--art-letters (nth 0 language)))))))

(defun repodetails--field-one (label value)
  "Return the field LABEL holding VALUE, or nil when VALUE is nil."
  (when value (cons label (list value))))

(defun repodetails--dependencies-line (description)
  "Return the dependencies of DESCRIPTION, with what manages them."
  (when-let* ((count (plist-get description :dependencies)))
             (let ((manager (plist-get description :package-manager)))
               (if manager
                 (format "%d (%s)" count manager)
                 (number-to-string count)))))

(defun repodetails--pending-line (description)
  "Return the uncommitted changes of DESCRIPTION, as `ADDED+ REMOVED-'."
  (when-let* ((pending (plist-get description :pending)))
             (format "%d+ %d-" (car pending) (cdr pending))))

(defun repodetails--size-line (description)
  "Return the size of DESCRIPTION, with how many files it is."
  (when-let* ((files (plist-get description :files))
              ((> files 0)))
             (format "%s (%d %s)" (repodetails--bytes (plist-get description :size)) files
                     (if (= files 1) "file" "files"))))

(defun repodetails--languages-field (description)
  "Return the languages of DESCRIPTION as a field: a bar and a line of chips."
  (let* ((languages (plist-get description :languages))
         (total (plist-get description :lines))
         (shown (seq-take languages repodetails-number-of-languages)))
    (when shown
      (let ((chips (mapconcat (lambda (language)
                                (concat (repodetails--chip (nth 2 language)) " "
                                        (format "%s (%s)" (nth 0 language)
                                                (repodetails--percentage (nth 1 language)
                                                                         total))))
                              shown " "))
            (more (- (length languages) (length shown))))
        (cons "Languages"
              (append (when repodetails-show-palette
                        (list (repodetails--palette languages total)))
                      (list chips)
                      (when (> more 0) (list (format "(%d more)" more)))))))))

(defun repodetails--authors-field (description)
  "Return the authors of DESCRIPTION as a field, the most commits first."
  (let ((shown (seq-take (plist-get description :authors)
                         repodetails-number-of-authors)))
    (when shown
      (cons (if (= (or (plist-get description :contributors) 0) 1)
              "Author" "Authors")
            (mapcar (lambda (author)
                      (format "%s %s (%d)%s"
                              (repodetails--percentage (nth 2 author)
                                                       (plist-get description :commits))
                              (nth 0 author)
                              (nth 2 author)
                              (if (and repodetails-show-email (nth 1 author))
                                (format " <%s>" (nth 1 author))
                                "")))
                    shown)))))

(defun repodetails--churn-field (description)
  "Return the files of DESCRIPTION that churn, as a field."
  (when-let* ((churn (plist-get description :churn))
              (files (seq-take (plist-get churn :files)
                               repodetails-number-of-file-churns)))
             (when files
               (cons (format "Churn (%d)" (plist-get churn :commits))
                     (mapcar (lambda (file) (format "%s %d" (car file) (cdr file)))
                             files)))))

(defun repodetails--field (field description)
  "Return FIELD of DESCRIPTION as (LABEL . VALUES), or nil when it is empty."
  (pcase field
         ('project (repodetails--field-one "Project" (plist-get description :project)))
         ('description (repodetails--field-one "Description"
                                               (plist-get description :description)))
         ('head (repodetails--field-one "HEAD" (plist-get description :head)))
         ('pending (repodetails--field-one "Pending" (repodetails--pending-line description)))
         ('version (repodetails--field-one "Version" (plist-get description :version)))
         ('created (repodetails--field-one
                    "Created"
                    (repodetails--when (plist-get description :created))))
         ('languages (repodetails--languages-field description))
         ('dependencies (repodetails--field-one "Dependencies"
                                                (repodetails--dependencies-line description)))
         ('authors (repodetails--authors-field description))
         ('last-change (repodetails--field-one
                        "Last change"
                        (repodetails--when (plist-get description :last-change))))
         ('contributors (repodetails--field-one
                         "Contributors"
                         (repodetails--number (plist-get description :contributors))))
         ('url (repodetails--field-one "URL" (plist-get description :url)))
         ('commits (repodetails--field-one
                    "Commits"
                    (repodetails--number (plist-get description :commits))))
         ('churn (repodetails--churn-field description))
         ('lines-of-code (repodetails--field-one
                          "Lines of code"
                          (repodetails--number (plist-get description :lines))))
         ('size (repodetails--field-one "Size" (repodetails--size-line description)))
         ('license (repodetails--field-one "License" (plist-get description :license)))))

(defun repodetails--fields-lines (description)
  "Return the fields of DESCRIPTION as (LABEL . VALUES) pairs, in order.

A field that has nothing to say is not in the answer, and neither is one
`repodetails-fields' does not name."
  (let ((fields nil))
    (dolist (field (seq-uniq repodetails-fields))
      (when-let* ((lines (repodetails--field field description)))
                 (push lines fields)))
    (nreverse fields)))

(defun repodetails--columns (fields color)
  "Return FIELDS as lines of text, with their labels drawn in COLOR.

FIELDS is a list of (LABEL . VALUES), and a field with more than one value
has its label on the first of them and the rest indented under it."
  (let* ((widths (mapcar (lambda (field) (length (car field))) fields))
         (column (if widths (1+ (apply #'max widths)) 0))
         (indent (make-string (+ column 2) ?\s))
         (lines nil))
    (dolist (field fields)
      (let ((label (car field))
            (first t))
        (dolist (value (cdr field))
          (push (if first
                  (concat (propertize label
                                      'face (list :foreground color :weight 'bold))
                          (make-string (- column (length label)) ?\s)
                          ": " value)
                  (concat indent value))
                lines)
          (setq first nil))))
    (nreverse lines)))

(defun repodetails--block (description)
  "Return DESCRIPTION drawn as the text a block of the screen shows."
  (let* ((lines (repodetails--columns (repodetails--fields-lines description)
                                      (repodetails--main-color description)))
         (art (when repodetails-show-art (repodetails--art description)))
         (width (if art (apply #'max (mapcar #'length art)) 0))
         (height (max (length lines) (length art)))
         (out nil))
    (dotimes (row height)
      (let ((art-line (nth row art))
            (line (nth row lines)))
        (push (if art
                (concat art-line (make-string (- width (length art-line)) ?\s) "  "
                        (or line ""))
                (or line ""))
              out)))
    (concat (string-join (nreverse out) "\n") "\n")))

;;;
;;; ====== Asking for it ======
;;;

(defvar repodetails--cache (make-hash-table :test #'equal)
  "What a block said, by repository, commit and settings.

A description is worth keeping for the session it was got in, and for no
longer: the same commit described with the same settings would be the same
words, and a file on disk would have to say when it stopped being true -- a
working tree that was edited, a branch that was fetched.")

(defun repodetails--settings ()
  "Return the settings a description depends on, as a list."
  (list repodetails-fields repodetails-number-of-authors
        repodetails-number-of-languages repodetails-number-of-file-churns
        repodetails-churn-commits repodetails-show-art repodetails-show-palette
        repodetails-iso-time repodetails-show-email repodetails-skip-bots
        repodetails-skip-merges repodetails-include-hidden repodetails-exclude))

(defun repodetails--cache-key (repository)
  "Return what a description of REPOSITORY depends on, as a key."
  (list (plist-get repository :directory)
        (plist-get repository :head)
        (repodetails--settings)))

(defun repodetails--failure (status message)
  "Return why a repository could not be read, from STATUS and MESSAGE.

The answer is one line: the last thing git said, which is the line that
names the reason."
  (let ((lines (seq-filter (lambda (line) (not (string-empty-p (string-trim line))))
                           (split-string message "\n"))))
    (cond
      (lines (string-trim (car (last lines))))
      ((zerop status) "git said nothing")
      (t (format "git exited with %s" status)))))

(defun repodetails--settle (directory history)
  "Describe DIRECTORY from HISTORY and put its block on the screen.

HISTORY is what git said about the commits, or nil for a repository that has
none yet.  The block is kept in `repodetails--cache' under what it depends
on, so that the next screen asks for nothing."
  (let ((text (repodetails--block (repodetails--description directory history))))
    (when-let* ((repository (repodetails--repository directory)))
               (puthash (repodetails--cache-key repository) text repodetails--cache))
    (repodetails--update directory :text text :status 'done :message nil)))

(defun repodetails--ask (repository)
  "Describe REPOSITORY from `repodetails--cache', or queue it to be asked.

Return non-nil when the answer was already there and has been put in place,
nil when the repository is waiting its turn: what was described in this
session is on the screen at once, and the rest arrives."
  (if-let* ((cached (gethash (repodetails--cache-key repository)
                             repodetails--cache)))
           (progn
             (repodetails--update (plist-get repository :directory)
                                  :text cached :status 'done :message nil)
             t)
           (let ((directory (plist-get repository :directory)))
             (when (and (not (eq (plist-get repository :status) 'running))
                        (not (member directory repodetails--queue)))
               (setq repodetails--queue
                     (append repodetails--queue (list directory))))
             nil)))

(defun repodetails--describe (&optional only)
  "Describe the repositories this buffer cannot describe.

ONLY, when it is given, is a list of directories to limit it to.  A
description that is in `repodetails--cache' is not asked for again: it is put in
place, and the repository shows it at once."
  (unless (executable-find "git")
    (user-error "Git is not installed, so there is nothing to describe"))
  (dolist (repository repodetails--repositories)
    (when (or (null only) (member (plist-get repository :directory) only))
      (repodetails--ask repository)))
  (repodetails--pump))

(defun repodetails--only-fill (directory)
  "Read DIRECTORY's HEAD and describe it.

A screen of one repository reads what the fleet's reading would have said of
it -- the commit it is at and when that was -- with one git call rather than
a process that walks the directories, and describes it in the background
like every other repository."
  (let* ((head (and (executable-find "git") (repodetails--head directory)))
         (revision (when head (format "%s %s" (car head) (cdr head)))))
    (repodetails--found directory (or revision ""))
    (repodetails--describe (list (file-name-as-directory (expand-file-name directory))))))

(defun repodetails--pump ()
  "Start as many repositories as `repodetails-parallelism' allows."
  (while (and repodetails--queue
              (< (length repodetails--running) repodetails-parallelism))
    (repodetails--start (pop repodetails--queue))))

(defun repodetails--start (directory)
  "Read DIRECTORY's history, and describe it when the answer arrives.

A repository with no commit has no history to read, and what it is is its
working tree: that one is described here and now."
  (if (plist-get (repodetails--repository directory) :head)
    (let* ((buffer (current-buffer))
           (output (generate-new-buffer " *repodetails history*"))
           (errors (generate-new-buffer " *repodetails errors*"))
           (process (make-process
                     :name (format "repodetails history %s" (repodetails--short-name directory))
                     :buffer output
                     :stderr errors
                     :command (append
                               (list "git" "-C" directory "log"
                                     (concat "--format=" repodetails--history-format))
                               (when repodetails-skip-merges (list "--no-merges")))
                     :connection-type 'pipe
                     :noquery t
                     :coding 'utf-8-unix
                     :sentinel (lambda (process _event)
                                 (when (memq (process-status process) '(exit signal))
                                   (repodetails--finish process buffer output errors))))))
      (process-put process 'repodetails-directory directory)
      (push process repodetails--running)
      (repodetails--update directory :status 'running))
    (repodetails--settle directory nil)))

(defun repodetails--finish (process buffer output errors)
  "Take what PROCESS, git, said of a repository, and put its block in BUFFER.

OUTPUT is the buffer its history was collected in and ERRORS the one its
standard error was, and both are killed here: they have said what they had
to say, and the screen is what keeps it."
  (let ((status (process-exit-status process))
        (history (with-current-buffer output (buffer-string)))
        (message (string-trim (with-current-buffer errors (buffer-string))))
        (directory (process-get process 'repodetails-directory)))
    (when (buffer-live-p buffer)
      (with-current-buffer buffer
        (setq repodetails--running (delq process repodetails--running))
        ;; A process the screen has given up on says nothing: it was killed
        ;; because its answer would have been about settings that are no
        ;; longer the ones being asked with.
        (unless (process-get process 'repodetails-cancelled)
          (if (zerop status)
            (repodetails--settle directory history)
            (repodetails--update directory :status 'failed
                                 :message (repodetails--failure status message)))
          (repodetails--pump)
          (when (get-buffer-window buffer)
            (repodetails--render)))))
    (kill-buffer output)
    (kill-buffer errors)))

(defun repodetails--cancel ()
  "Stop the processes this screen started, and what is waiting for one.

A repository whose history was being read is left waiting rather than
described: what it was being asked has changed, and it will be asked again."
  (repodetails--stop-reading)
  (dolist (process repodetails--running)
    (when-let* ((directory (process-get process 'repodetails-directory)))
               (repodetails--update directory :status 'pending))
    (when (process-live-p process)
      (process-put process 'repodetails-cancelled t)
      (delete-process process)))
  (setq repodetails--running nil
        repodetails--queue nil))

;;;
;;; ====== Drawing it ======
;;;

(defun repodetails--ago (time &optional now)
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

(defun repodetails--shown ()
  "Return the repositories the screen shows, in the order it shows them."
  (if (or (null repodetails--filter) (string-empty-p repodetails--filter))
    repodetails--repositories
    (seq-filter (lambda (repository)
                  (string-match-p repodetails--filter (plist-get repository :name)))
                repodetails--repositories)))

(defun repodetails--heading (repository)
  "Return the heading line of REPOSITORY, as text with its faces.

It says the repository's name, when it last changed, and -- while it has not
been described yet -- an ellipsis, which is this module's own way of saying
that the block under it is still being written."
  (let ((status (plist-get repository :status))
        (time (plist-get repository :time)))
    (concat (propertize (if (plist-get repository :folded) "▸" "▾") 'face 'bold)
            " "
            (propertize (plist-get repository :name) 'face 'bold)
            (if time
              (concat (propertize "  ·  " 'face 'shadow)
                      (propertize (repodetails--ago time) 'face 'shadow))
              "")
            (if (memq status '(pending running))
              (concat (propertize "  ·  " 'face 'shadow)
                      (propertize "…" 'face 'shadow))
              ""))))

(defun repodetails--key-hints ()
  "Return the keys the screen is read with, as a list of what they do.

A screen of one repository is offered the keys that mean something there:
there is no order to change and nothing to filter, and a key that would do
nothing is not a key worth naming."
  (append '("g again" "r this one" "RET Magit" "o dired" "b browser"
            "TAB fold")
          (unless repodetails--only
            (append '("s order")
                    (if repodetails--filter '("F everything") '("f filter"))))
          '("m what it shows")))

(defun repodetails--only-state ()
  "Return what the screen of one repository says of how far it has got."
  (pcase (plist-get (repodetails--repository repodetails--only) :status)
         ('done "described")
         ('failed "it could not be described")
         ('running "reading its history")
         (_ "waiting to be described")))

(defun repodetails--render-header ()
  "Insert what the screen is, how far it has got, and the keys that read it."
  (let* ((total (length repodetails--repositories))
         (shown (length (repodetails--shown)))
         ;; A repository that could not be described has been described:
         ;; what it has to say about it is why it will not be.
         (described (seq-count (lambda (repository)
                                 (memq (plist-get repository :status) '(done failed)))
                               repodetails--repositories)))
    (insert (propertize
             ;; One repository says which one rather than how many: the
             ;; count of one is the block's heading, and the directory is
             ;; what tells two checkouts of the same name apart.
             (if repodetails--only
               (format "repodetails · %s · %s"
                       (file-name-nondirectory (directory-file-name repodetails--only))
                       (abbreviate-file-name (directory-file-name repodetails--only)))
               (format "repodetails · %d %s%s"
                       total
                       (if (= total 1) "repository" "repositories")
                       (if repodetails-directories
                         (format " in %s"
                                 (mapconcat #'abbreviate-file-name
                                            repodetails-directories ", "))
                         "")))
             'face 'bold)
            "\n")
    (insert (propertize
             (string-join
              (delq nil
                    (if repodetails--only
                      (list (repodetails--only-state)
                            (and (/= shown total) (format "%d shown" shown)))
                      (list (if (eq repodetails-order 'recent)
                              "the last change first" "by name")
                            (cond ((process-live-p repodetails--reader)
                                   "reading the repositories")
                                  ((zerop total) "nothing to describe")
                                  ((= described total) (format "all %d described" total))
                                  (t (format "%d of %d described" described total)))
                            (and repodetails--filter
                                 (format "only “%s”" repodetails--filter))
                            (and (/= shown total) (format "%d shown" shown)))))
              " · ")
             'face 'shadow)
            "\n")
    (insert (propertize (string-join (repodetails--key-hints) " · ") 'face 'shadow)
            "\n"
            ;; As wide as a block is drawn, and a little more, so that the
            ;; rule is a rule and not another column.
            (propertize (make-string 78 ?─) 'face 'shadow)
            "\n")))

(defun repodetails--render-repository (repository)
  "Insert the block of REPOSITORY, heading and all.

A repository that could not be described is its heading and the reason, and
not what an earlier description said about it: the refusal is the newer
thing."
  (let ((start (point))
        (text (plist-get repository :text))
        (status (plist-get repository :status)))
    (insert (repodetails--heading repository) "\n")
    (unless (plist-get repository :folded)
      (cond
        ((eq status 'failed)
         (insert (propertize (format "  %s\n" (plist-get repository :message))
                             'face 'error)))
        (text
          (insert text)
          (unless (bolp) (insert "\n")))))
    (push (list (plist-get repository :directory) start (point)) repodetails--blocks)
    ;; The whole block carries the repository it describes, so that a key
    ;; pressed anywhere in it -- or on the line under it -- knows which one.
    (put-text-property start (point) 'repodetails-repository repository)
    (insert "\n")))

(defun repodetails--render ()
  "Draw the screen in this buffer, and put point back where it was."
  (let ((inhibit-read-only t)
        (position (repodetails--position)))
    (erase-buffer)
    (setq repodetails--blocks nil)
    (repodetails--render-header)
    (let ((shown (repodetails--shown)))
      (cond
        (shown
          (dolist (repository shown)
            (repodetails--render-repository repository)))
        ;; Nothing found yet is not nothing there: while the directories are
        ;; being read the screen is empty because the answer is coming.  A
        ;; screen of one repository says nothing about the directories: what
        ;; it is about is one of them, and it is the buffer's name.
        ((and (null repodetails--repositories)
              (null repodetails--only)
              (not (process-live-p repodetails--reader)))
         (insert (propertize (format "  nothing under %s is a repository\n"
                                     (mapconcat #'abbreviate-file-name
                                                repodetails-directories ", "))
                             'face 'shadow)))
        ((null repodetails--repositories) nil)
        (t
          (insert (propertize (format "  no repository matches “%s”\n"
                                      repodetails--filter)
                              'face 'shadow)))))
    (if position
      (repodetails--restore position)
      (goto-char (point-min)))))

(defun repodetails--position ()
  "Return where point is, as (DIRECTORY . OFFSET), or nil when it is nowhere."
  (when-let* ((repository (repodetails--repository-at-point))
              (block (seq-find (lambda (block)
                                 (equal (nth 0 block) (plist-get repository :directory)))
                               repodetails--blocks)))
             (cons (nth 0 block) (- (point) (nth 1 block)))))

(defun repodetails--restore (position)
  "Put point back at POSITION, when it is still there.
POSITION is a (DIRECTORY . OFFSET) pair.

A block that was folded while point was in it is shorter than it was, and
point ends at its heading rather than past it."
  (when position
    (when-let* ((block (seq-find (lambda (block) (equal (nth 0 block) (car position)))
                                 repodetails--blocks)))
               (goto-char (min (+ (nth 1 block) (cdr position))
                               (max (nth 1 block) (1- (nth 2 block))))))))

;;;
;;; ====== At point ======
;;;

(defun repodetails--repository-at-point ()
  "Return the repository whose block point is in, or nil.

Point is in a block when it is on its text; a point on the blank line under
a block is in the block above it, which is what the keys that act on \"this
repository\" read."
  (or (get-text-property (point) 'repodetails-repository)
      (and (> (point) (point-min))
           (get-text-property (1- (point)) 'repodetails-repository))))

(defun repodetails--directory-at-point ()
  "Return the directory of the repository point is in, or say there is none."
  (if-let* ((repository (repodetails--repository-at-point)))
           (plist-get repository :directory)
           (user-error "Point is not in a repository")))

(defun repodetails--walk (step)
  "Move to the heading of the next repository, or back one with STEP -1."
  (let* ((starts (sort (mapcar #'cadr repodetails--blocks) #'<))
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

(defvar-keymap repodetails-mode-map
               :doc "The keys the repodetails screen is read with."
               :parent special-mode-map
               "n" #'repodetails-next
               "p" #'repodetails-previous
               "TAB" #'repodetails-toggle
               "<backtab>" #'repodetails-toggle-all
               "RET" #'repodetails-magit
               "m" #'repodetails-options
               "o" #'repodetails-dired
               "b" #'repodetails-browse
               "r" #'repodetails-refresh-one
               "s" #'repodetails-sort
               "f" #'repodetails-filter
               "F" #'repodetails-clear-filter
               "?" #'describe-mode)

(define-derived-mode repodetails-mode special-mode "repodetails"
  "The screen of every repository, and of what each one has become.

The blocks are in the order `repodetails-order' asks for, and what is in them is
the repository read: its languages, its authors, its history, its licence,
beside the art of its main language, drawn in that language's own colour.
Lines are not wrapped, because the drawing is not wrapped either.

`g' describes every repository again, `n' and `p' walk them, `TAB' folds the
block point is in, and `m' is what a block shows.  `repodetails-project' is this
mode with one block in it, for one repository, in a buffer named after it."
  (setq-local truncate-lines t
              revert-buffer-function #'repodetails--revert
              repodetails--repositories nil
              repodetails--queue nil
              repodetails--reader nil
              repodetails--running nil
              repodetails--blocks nil
              repodetails--filter nil)
  ;; Closing the screen stops the questions it was asking: a checkout with a
  ;; million commits takes seconds, and nobody wants that spent on a buffer
  ;; that is gone.
  (add-hook 'kill-buffer-hook #'repodetails--cancel nil t))

(defun repodetails--revert (&rest _)
  "Describe every repository again, and draw the screen again."
  (repodetails-refresh))

;;;
;;; ====== Reading it ======
;;;

(defun repodetails-next ()
  "Move to the next repository of the screen."
  (interactive)
  (repodetails--walk 1))

(defun repodetails-previous ()
  "Move to the previous repository of the screen."
  (interactive)
  (repodetails--walk -1))

(defun repodetails-toggle ()
  "Fold, or open, the block of the repository point is in."
  (interactive)
  (let* ((repository (repodetails--repository-at-point))
         (directory (plist-get repository :directory)))
    (unless directory (user-error "Point is not in a repository"))
    (repodetails--update directory
                         :folded (not (plist-get (repodetails--repository directory)
                                                 :folded)))
    (repodetails--render)))

(defun repodetails-toggle-all ()
  "Fold every block, or open every one, whichever there is more of."
  (interactive)
  (let ((fold (seq-some (lambda (repository) (not (plist-get repository :folded)))
                        (repodetails--shown))))
    (dolist (repository (repodetails--shown))
      (repodetails--update (plist-get repository :directory) :folded fold))
    (repodetails--render)))

(defun repodetails-sort ()
  "Show the repositories by name, or by the last change, one after the other."
  (interactive)
  (setq repodetails-order (if (eq repodetails-order 'recent) 'name 'recent))
  (setq repodetails--repositories
        (repodetails--in-order repodetails--repositories))
  (repodetails--render)
  (message "The repositories, %s"
           (if (eq repodetails-order 'recent) "the last change first" "by name")))

(defun repodetails-filter (pattern)
  "Show only the repositories whose name matches PATTERN.

PATTERN is a regexp, and an empty one shows every repository, which is what
`F' does as well."
  (interactive (list (read-regexp "Only the repositories matching"
                                  repodetails--filter)))
  (setq repodetails--filter (unless (string-empty-p pattern) pattern))
  (repodetails--render)
  (message "%s" (if repodetails--filter
                  (format "Only the repositories matching %s" repodetails--filter)
                  "Every repository")))

(defun repodetails-clear-filter ()
  "Show every repository again."
  (interactive)
  (setq repodetails--filter nil)
  (repodetails--render))

(defun repodetails-magit ()
  "Show the Magit status of the repository point is in."
  (interactive)
  (magit-status (repodetails--directory-at-point)))

(defun repodetails-dired ()
  "Open the directory of the repository point is in, in Dired."
  (interactive)
  (dired-other-window (repodetails--directory-at-point)))

(defun repodetails-browse ()
  "Open the page of the repository point is in, in the browser."
  (interactive)
  (let ((directory (repodetails--directory-at-point)))
    (if-let* ((url (repodetails-remote-url directory)))
             (browse-url (repodetails-web-url url))
             (user-error "%s has no remote to open" (abbreviate-file-name directory)))))

;;;
;;; ====== Where a repository came from ======
;;;

(defun repodetails-remote-url (directory)
  "Return the URL of DIRECTORY's `origin', or of its first remote, or nil."
  (or (repodetails--git directory "remote" "get-url" "origin")
      (when-let* ((remotes (repodetails--git directory "remote"))
                  (first (car (split-string remotes "\n" t))))
                 (repodetails--git directory "remote" "get-url" first))))

(defun repodetails--ssh-hostname (alias)
  "Return the machine ssh's ALIAS stands for, or nil when it is not an alias.

`~/.ssh/config' is a list of `Host NAME' blocks, each with its own settings,
and a `HostName' in one of them is the machine that block's names are for.
The configuration on this machine reaches GitHub as `Host personal.github.com'
with a `HostName github.com' under it, because the key that is registered
there is GitHub's -- so the alias is what a remote says and the host name is
what the page is at."
  (let ((config (expand-file-name repodetails-ssh-config))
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

(defun repodetails-web-url (url)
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
                (or (repodetails--ssh-hostname host) host)
                (string-remove-suffix ".git" (string-remove-suffix "/" path))))
      trimmed)))

;;;
;;; ====== Asking again ======
;;;

(defun repodetails-refresh ()
  "Describe every repository again.

What the screen already says is kept until the new answer arrives, so that
refreshing it does not empty it: a block a reader is in the middle of is
still there, saying the old thing, while it says it again.  The screen of
one repository describes that one and walks nothing -- the fleet is not
what it is showing, and the descriptions of the fleet are not what it is
giving up -- and what the other repositories were described as is kept."
  (interactive)
  (repodetails--cancel)
  (if repodetails--only
    (progn
      (when-let* ((repository (repodetails--repository repodetails--only)))
                 (remhash (repodetails--cache-key repository) repodetails--cache))
      (repodetails--only-fill repodetails--only))
    (clrhash repodetails--cache)
    (repodetails--read))
  (repodetails--render))

(defun repodetails-refresh-one ()
  "Describe the repository point is in again."
  (interactive)
  (let* ((repository (repodetails--repository-at-point))
         (directory (plist-get repository :directory)))
    (unless directory (user-error "Point is not in a repository"))
    (remhash (repodetails--cache-key repository) repodetails--cache)
    (repodetails--describe (list directory))
    (repodetails--render)))

;;;
;;; ====== What a block shows ======
;;;
;; The settings are what makes a block say one thing rather than another, and
;; the ones worth changing while the screen is looked at are here.  Every one
;; of them is part of what a description is -- the same commit described with
;; the art left out is a different description -- so changing one describes
;; the repositories again.

(defun repodetails--redescribe ()
  "Describe every repository again, with the settings as they are now."
  (when (derived-mode-p 'repodetails-mode)
    (repodetails--cancel)
    (repodetails--describe)
    (repodetails--render)))

(defun repodetails--standard (variable)
  "Return the standard value of VARIABLE, one of the settings."
  (eval (car (get variable 'standard-value)) t))

(defun repodetails--set-count (variable prompt)
  "Set VARIABLE, how many of a thing a block names, from a number at PROMPT.

A number of zero or less puts the standard value back, rather than asking
for none of a thing."
  (let ((number (read-number (concat prompt ": ") (symbol-value variable))))
    (set variable (if (> number 0) number (repodetails--standard variable)))
    (repodetails--redescribe)
    (message "%s: %s" prompt (symbol-value variable))))

(defun repodetails-set-authors ()
  "How many of a repository's authors a block names."
  (interactive)
  (repodetails--set-count 'repodetails-number-of-authors "Authors to show"))

(defun repodetails-set-languages ()
  "How many of a repository's languages a block names."
  (interactive)
  (repodetails--set-count 'repodetails-number-of-languages "Languages to show"))

(defun repodetails-set-churns ()
  "How many files of a repository's churn a block names."
  (interactive)
  (repodetails--set-count 'repodetails-number-of-file-churns "File churns to show"))

(defun repodetails-set-fields ()
  "Choose the fields a block shows, from the fields there are."
  (interactive)
  (let* ((names (mapcar #'symbol-name repodetails--all-fields))
         (chosen (completing-read-multiple "The fields to show: " names nil t
                                           (mapconcat #'symbol-name repodetails-fields ","))))
    (setq repodetails-fields (seq-filter (lambda (field) (member (symbol-name field) chosen))
                                         repodetails--all-fields))
    (repodetails--redescribe)
    (message "The fields shown: %s"
             (if repodetails-fields
               (mapconcat #'symbol-name repodetails-fields ", ")
               "none"))))

(defmacro repodetails--def-toggle (name variable description)
  "Define the command NAME, which turns VARIABLE, a setting, on and off.

DESCRIPTION is what the setting is about, which is what the message says it
has turned on or off."
  `(defun ,name ()
     ,(format "Turn %s on or off, and describe the repositories again." description)
     (interactive)
     (setq ,variable (not ,variable))
     (repodetails--redescribe)
     (message "%s %s" ,description (if ,variable "on" "off"))))

(repodetails--def-toggle repodetails-toggle-art repodetails-show-art
  "the art")
(repodetails--def-toggle repodetails-toggle-palette repodetails-show-palette
  "the palette")
(repodetails--def-toggle repodetails-toggle-times repodetails-iso-time
  "the dates as ISO 8601")
(repodetails--def-toggle repodetails-toggle-bots repodetails-skip-bots
  "commits by bots, left out")
(repodetails--def-toggle repodetails-toggle-merges repodetails-skip-merges
  "merge commits, left out")
(repodetails--def-toggle repodetails-toggle-email repodetails-show-email
  "the authors' addresses")
(repodetails--def-toggle repodetails-toggle-hidden repodetails-include-hidden
  "hidden files, counted")

;; `transient' is asked for when the menu is opened, and not when this file is
;; read: the menu is a thing pressed at a screen, so a screen is also the
;; latest moment it can be needed.  It is defined then, once.
(defun repodetails-options ()
  "What a block shows, in a menu."
  (interactive)
  (require 'transient)
  (unless (fboundp 'repodetails-menu)
    (repodetails--define-menu))
  (call-interactively #'repodetails-menu))

(defun repodetails--define-menu ()
  "Define `repodetails-menu', the settings of the screen.
Transient is here when this is called, and the menu is made once."
  (transient-define-prefix repodetails-menu ()
                           "repodetails: what the screen asks for, and what it shows."
                           [["the screen"
                             ("g" "describe every repository again" repodetails-refresh)
                             ("r" "describe this one again" repodetails-refresh-one)
                             ("s" "the order of the repositories" repodetails-sort)
                             ("f" "only the repositories whose name matches" repodetails-filter)
                             ("F" "every repository again" repodetails-clear-filter)]
                            ["what is drawn"
                             ("a" "the art, on and off"
                              repodetails-toggle-art :transient t)
                             ("p" "the palette, on and off"
                              repodetails-toggle-palette :transient t)
                             ("i" "the dates as ISO 8601"
                              repodetails-toggle-times :transient t)
                             ("B" "commits by bots, left out"
                              repodetails-toggle-bots :transient t)
                             ("M" "merge commits, left out"
                              repodetails-toggle-merges :transient t)
                             ("e" "the authors' addresses"
                              repodetails-toggle-email :transient t)
                             ("h" "hidden files, counted"
                              repodetails-toggle-hidden :transient t)]
                            ["how much of it"
                             ("A" "how many authors" repodetails-set-authors)
                             ("L" "how many languages" repodetails-set-languages)
                             ("C" "how many file churns" repodetails-set-churns)
                             ("d" "the fields shown" repodetails-set-fields)]]))

;;;###autoload

;;;###autoload
(defun repodetails ()
  "Show every repository of `repodetails-directories', and what it is.

Nothing is waited for: the window opens at once and the reading starts in
the background, so the directories are walked and the repositories described
while the screen is being read -- `repodetails-parallelism' of them at a
time, what was described earlier in this session at once.  The keys are
under the rule at the top of the buffer, and `m' is what a block shows."
  (interactive)
  (let ((buffer (get-buffer-create repodetails-buffer-name)))
    (with-current-buffer buffer
      (unless (derived-mode-p 'repodetails-mode)
        (repodetails-mode))
      (repodetails--read)
      (repodetails--render))
    (pop-to-buffer buffer)))

;;;###autoload

;;;###autoload
(defun repodetails-project (&optional directory)
  "Show DIRECTORY, one repository, and what it has become.

This is the screen of `repodetails' with one repository in it: the same
mode, the same keys, the same block -- the languages and how much of each,
the authors, the art, in the colours each language is drawn in.  Nothing is
walked to find it: the repository point is in is the one asked about -- the
block of the fleet's screen, or the project of the buffer -- and from
anywhere else it is picked from the checkouts under `repodetails-directories'.
A prefix argument asks for a directory of one's own instead.  What is drawn
is the fleet's description of that repository, kept in the same cache by
directory, commit and settings, so a repository described on one screen is
on the other at once; `g' describes it again and touches nothing else.

A directory that is not in a repository is refused rather than described:
there is nothing to read about one, and a screen of a failure is not what
was asked for."
  (interactive
    (list (if current-prefix-arg
            (read-directory-name
             "Repository: "
             (or (when-let* ((project (project-current)))
                            (project-root project))
                 default-directory))
            (repodetails--project-directory))))
  (let* ((wanted (or directory default-directory))
         (root (or (repodetails--toplevel wanted)
                   (user-error "%s is not in a repository, so there is nothing to describe"
                               (abbreviate-file-name (expand-file-name wanted)))))
         (buffer (get-buffer-create
                  (format repodetails-project-buffer-name
                          (file-name-nondirectory (directory-file-name root))))))
    (with-current-buffer buffer
      (unless (derived-mode-p 'repodetails-mode)
        (repodetails-mode))
      ;; Another repository is another screen: what this buffer was saying is
      ;; not about the one it is about now.
      (unless (equal repodetails--only root)
        (repodetails--cancel)
        (setq repodetails--repositories nil))
      (setq repodetails--only root)
      (repodetails--only-fill root)
      (repodetails--render))
    (pop-to-buffer buffer)))

(provide 'repodetails)

;;; repodetails.el ends here
