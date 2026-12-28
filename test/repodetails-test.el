;;; repodetails-test.el --- The fleet screen, and what it reads  -*- lexical-binding: t -*-

;; SPDX-License-Identifier: MIT
;; Copyright © Josep Bigorra <jjbigorra@gmail.com>

;;; Commentary:

;; What the reading says in records, what a repository is measured as, how a
;; block is drawn and what the screen's keys do.  A test that needs `git' says
;; so and is skipped where there is none.
;;
;;   maak test

;;; Code:

(require 'cl-lib)
(require 'ert)
(require 'seq)
(require 'subr-x)

(add-to-list 'load-path
             (expand-file-name ".." (file-name-directory (file-truename load-file-name))))
(require 'repodetails)

(defun repodetails-test--temp-directory ()
  "Return a new empty temporary directory."
  (make-temp-file "repodetails-test-project-" t))

(defun repodetails-test--git (directory &rest arguments)
  "Run git in DIRECTORY with ARGUMENTS, and return what it said.

The identity and the signing of the commits are this test's own: a machine
whose git signs every commit with a key it does not have would otherwise
fail the fixtures rather than the package."
  (with-temp-buffer
    (let ((default-directory (file-name-as-directory (expand-file-name directory))))
      (apply #'call-process "git" nil t nil
             (append (list "-c" "commit.gpgsign=false"
                           "-c" "user.name=Ann"
                           "-c" "user.email=ann@example.com")
                     arguments))
      (buffer-string))))

(defmacro repodetails-test--with-repositories (names &rest body)
  "Run BODY with `root' holding directories NAMES, some of them repositories.

A name ending in `/' is a repository with a `.git' directory in it, a name
ending in `!' is one with a `.git' file, as a worktree keeps, and a plain
name is a directory that is not a repository at all."
  (declare (indent 1))
  `(let ((root (file-name-as-directory (repodetails-test--temp-directory))))
     (unwind-protect
       (progn
         (dolist (name ,names)
           (let* ((repository (string-suffix-p "/" name))
                  (worktree (string-suffix-p "!" name))
                  (plain (string-remove-suffix "!" (string-remove-suffix "/" name)))
                  (directory (expand-file-name plain root)))
             (make-directory directory t)
             (cond (repository (make-directory (expand-file-name ".git" directory) t))
                   (worktree (with-temp-file (expand-file-name ".git" directory)
                               (insert "gitdir: /elsewhere\n"))))))
         (let ((repodetails-directories (list root)))
           ,@body))
       (delete-directory root t))))

(defun repodetails-test--git-init (directory)
  "Make DIRECTORY a repository git itself agrees is one.

The fixtures above make the `.git' a checkout has, which is all the reading
looks for; a question git is asked -- what the root of the repository is --
is answered only by a repository git initialised."
  (call-process "git" nil nil nil "-C" directory "init" "-q"))

;;
;; ====== The fleet: every repository, and what it has become ======
;;

(ert-deftest repodetails/what-the-reading-says-is-read-in-records ()
  "The records are pairs of NUL-ended fields, and a field may arrive alone."
  (let ((answer (repodetails--split-records
                 "/repos/alpha/\0abc 100\0/repos/beta/\0\0")))
    ;; The repository with no commit is a record with an empty revision.
    (should (equal (car answer)
                   '(("/repos/alpha/" . "abc 100") ("/repos/beta/" . ""))))
    (should (equal (cdr answer) "")))
  ;; The answer is a pipe and says what it has when it has it: a directory
  ;; whose revision has not arrived yet is kept and read again, not dropped.
  (let* ((first (repodetails--split-records "/repos/alpha/\0"))
         (second (repodetails--split-records (concat (cdr first) "\0"))))
    (should-not (car first))
    (should (equal (cdr first) "/repos/alpha/\0"))
    (should (equal (car second) '(("/repos/alpha/" . ""))))
    (should (equal (cdr second) "")))
  (let* ((first (repodetails--split-records "/repos/al"))
         (second (repodetails--split-records (concat (cdr first) "pha/\0abc 1")))
         (third (repodetails--split-records (concat (cdr second) "00\0"))))
    (should-not (car first))
    (should-not (car second))
    (should (equal (car third) '(("/repos/alpha/" . "abc 100"))))
    (should (equal (cdr third) ""))))

(ert-deftest repodetails/the-directories-are-read-in-the-background ()
  "The screen opens at once, and what is under the directories arrives after it."
  (skip-unless (and (executable-find "sh") (executable-find "git")))
  (repodetails-test--with-repositories '("alpha/" "beta!" "gamma" ".hidden/")
    (let ((buffer (generate-new-buffer "*repodetails test*")))
      (unwind-protect
        (with-current-buffer buffer
          (repodetails-mode)
          (repodetails--read)
          ;; Nothing was waited for: the screen is drawn and the reading is
          ;; still going on, with no repository on it yet.
          (repodetails--render)
          (should (process-live-p repodetails--reader))
          (should-not repodetails--repositories)
          (should (string-match-p "reading the repositories" (buffer-string)))
          (let ((waited 0))
            (while (and (process-live-p repodetails--reader) (< waited 100))
              (accept-process-output nil 0.1)
              (setq waited (1+ waited))))
          ;; What has a `.git' is a repository, a directory or the file a
          ;; worktree keeps, and a repository with no commit has no date.
          (should (equal (mapcar (lambda (repository) (plist-get repository :name))
                                 repodetails--repositories)
                         '("alpha" "beta")))
          (should (equal (mapcar (lambda (repository) (plist-get repository :head))
                                 repodetails--repositories)
                         '(nil nil))))
        (kill-buffer buffer)))))

(ert-deftest repodetails/a-repository-is-shown-by-name-or-by-its-last-change ()
  (let ((repositories (list (list :name "beta" :time 300)
                            (list :name "alpha" :time 200)
                            (list :name "gamma" :time nil))))
    (let ((repodetails-order 'name))
      (should (equal (mapcar (lambda (one) (plist-get one :name))
                             (repodetails--in-order (copy-sequence repositories)))
                     '("alpha" "beta" "gamma"))))
    (let ((repodetails-order 'recent))
      ;; Newest first, and a repository with no commit yet -- no date to be
      ;; new by -- comes last rather than first.
      (should (equal (mapcar (lambda (one) (plist-get one :name))
                             (repodetails--in-order (copy-sequence repositories)))
                     '("beta" "alpha" "gamma"))))))

(ert-deftest repodetails/a-language-is-told-by-the-extension-of-a-file ()
  "The language of a file is what its name says, and only counted languages."
  (should (equal (plist-get (repodetails--language-of "repodetails.el") :name) "Emacs Lisp"))
  (should (equal (plist-get (repodetails--language-of "src/main.rs") :name) "Rust"))
  (should (equal (plist-get (repodetails--language-of "Makefile") :name) "Makefile"))
  (should (equal (plist-get (repodetails--language-of "CMakeLists.txt") :name) "CMake"))
  ;; A readme is prose and a licence is not a language: neither is counted.
  (should-not (repodetails--language-of "README.md"))
  (should-not (repodetails--language-of "LICENSE")))

(ert-deftest repodetails/lines-of-code-are-counted-without-blanks-and-comments ()
  (let ((file (make-temp-file "repodetails-test-" nil ".el")))
    (unwind-protect
      (progn
        (with-temp-file file
          (insert ";;; a comment\n"
                  "\n"
                  "(message \"hi\") ; and a note\n"
                  "   \n"
                  ";; another\n"
                  "(provide 'x)\n"))
        (should (equal (repodetails--lines-of-code file ";") 2))
        ;; A file that is not text is not a file of code.
        (with-temp-file file (insert "a\0b\nc\n"))
        (should (equal (repodetails--lines-of-code file ";") 0)))
      (delete-file file))))

(ert-deftest repodetails/a-size-is-said-in-the-units-a-person-reads ()
  (should (equal (repodetails--bytes 108) "108 B"))
  (should (equal (repodetails--bytes 1024) "1.00 KiB"))
  (should (equal (repodetails--bytes 139643) "136.37 KiB"))
  (should (equal (repodetails--bytes (* 3 1024 1024)) "3.00 MiB")))

(ert-deftest repodetails/a-licence-is-read-from-its-text ()
  "The licence is what the licence file says, and nothing else."
  (should (equal (repodetails--license-of
                  "MIT License\n\nPermission is hereby granted, free of charge, ...")
                 "MIT"))
  (should (equal (repodetails--license-of "Apache License\nVersion 2.0, January 2004")
                 "Apache-2.0"))
  (should (equal (repodetails--license-of "GNU GENERAL PUBLIC LICENSE\nVersion 3")
                 "GPL-3.0"))
  (should (equal (repodetails--license-of "GNU LESSER GENERAL PUBLIC LICENSE\nVersion 2.1")
                 "LGPL-2.1"))
  (should (equal (repodetails--license-of
                  (concat "Redistribution and use in source and binary forms ..."
                          " Neither the name of the copyright holder ..."))
                 "BSD-3-Clause"))
  (should-not (repodetails--license-of "All rights reserved.")))

(ert-deftest repodetails/a-repository-is-described-from-its-history ()
  "What a block says is what the manifest says and what the history holds."
  (skip-unless (executable-find "git"))
  (repodetails-test--with-repositories '("alpha/")
    (let ((directory (expand-file-name "alpha/" root)))
      (repodetails-test--git-init directory)
      (with-temp-file (expand-file-name "alpha.el" directory)
        (insert ";;; alpha.el --- A thing that is tested\n\n"
                ";; Version: 1.2.3\n"
                ";; Package-Requires: ((emacs \"29.1\"))\n"
                "(provide 'alpha)\n"))
      (with-temp-file (expand-file-name "hello.scm" directory)
        (insert "; a comment\n(display \"hello\")\n(newline)\n"))
      (repodetails-test--git directory "add" "--all")
      (repodetails-test--git directory "commit" "-q" "-m" "first")
      (let* ((history (repodetails-test--git directory "log"
                                             (concat "--format=" repodetails--history-format)))
             (description (repodetails--description directory history)))
        (should (equal (plist-get description :project) "alpha"))
        (should (equal (plist-get description :description)
                       "A thing that is tested"))
        (should (equal (plist-get description :version) "1.2.3"))
        (should (equal (plist-get description :dependencies) 1))
        (should (equal (plist-get description :package-manager) "Elisp"))
        (should (equal (plist-get description :commits) 1))
        (should (equal (plist-get description :contributors) 1))
        (should (equal (mapcar (lambda (author) (nth 0 author))
                               (plist-get description :authors))
                       '("Ann")))
        ;; The Scheme file has two lines of code and the Emacs Lisp file one:
        ;; the comment line and the blank one are not lines of code.
        (should (equal (plist-get description :languages)
                       '(("Scheme" 2 "#1E4AEC") ("Emacs Lisp" 1 "#C065DB"))))
        (should (equal (plist-get description :lines) 3))
        (should (equal (plist-get description :files) 2))
        (should (> (plist-get description :size) 0))
        (should (string-match-p "\\`[0-9a-f]+ (master" (plist-get description :head)))
        (should (equal (plist-get description :churn)
                       (list :commits 1
                             :files '(("alpha.el" . 1) ("hello.scm" . 1)))))
        ;; Nothing is uncommitted yet, and then something is.
        (should-not (plist-get description :pending))
        (with-temp-file (expand-file-name "hello.scm" directory)
          (insert "; a comment\n(display \"hello\")\n(newline)\n(exit)\n"))
        (should (equal (repodetails--pending directory) (cons 1 0)))))))

(ert-deftest repodetails/a-block-is-drawn-with-its-fields ()
  "A block is the fields of a description, beside the art of its language."
  (let* ((description
          (list :project "alpha"
                :description "A thing"
                :head "abc1234 (trunk)"
                :languages '(("Emacs Lisp" 300 "#C065DB") ("Scheme" 100 "#1E4AEC"))
                :lines 400
                :authors '(("Ann" "ann@example.com" 3))
                :contributors 1
                :commits 3
                :last-change 1000000000
                :size 2048
                :files 2
                :license "MIT"))
         (block (repodetails--block description)))
    (should (string-match-p "Project *: alpha" block))
    (should (string-match-p "Description *: A thing" block))
    (should (string-match-p "HEAD *: abc1234 (trunk)" block))
    (should (string-match-p "Emacs Lisp (75.0 %)" block))
    (should (string-match-p "Scheme (25.0 %)" block))
    (should (string-match-p "Author *: 100.0 % Ann (3)" block))
    (should (string-match-p "Size *: 2.00 KiB (2 files)" block))
    (should (string-match-p "License *: MIT" block))
    ;; The label is drawn in the colour of the main language, and the chip
    ;; of a language in that language's own.
    (should (equal (get-text-property (string-match "Project" block) 'face block)
                   '(:foreground "#C065DB" :weight bold)))
    (should (equal (get-text-property (string-match "●" block) 'face block)
                   '(:foreground "#C065DB")))
    (should (equal (get-text-property (string-match "●" block
                                                    (1+ (string-match "●" block)))
                                      'face block)
                   '(:foreground "#1E4AEC")))
    ;; The art is the letters of the main language, drawn large.
    (should (string-match-p "█" (substring block 0 (string-match "Project" block))))
    ;; A field that is not asked for is not drawn, and the art can go.
    (let ((repodetails-fields '(project))
          (repodetails-show-art nil))
      (let ((plain (repodetails--block description)))
        (should (string-match-p "Project *: alpha" plain))
        (should-not (string-match-p "█" plain))
        (should-not (string-match-p "License" plain))))))

(ert-deftest repodetails/what-git-refuses-is-said-in-one-line ()
  "The reason is the last thing git said, not the whole report."
  (should (equal (repodetails--failure
                  128 (concat "fatal: your current branch 'trunk' does not have"
                              " any commits yet\n"))
                 "fatal: your current branch 'trunk' does not have any commits yet"))
  (should (equal (repodetails--failure 1 "") "git exited with 1")))

(ert-deftest repodetails/a-remote-names-the-page-it-is-at ()
  "Every way a remote is written names one page, and a path names none."
  ;; Without the reader's own ssh config, which may alias github.com.
  (let ((repodetails-ssh-config "/nonexistent/repodetails-test-ssh-config"))
    (should (equal (repodetails-web-url "git@github.com:someone/sift.git")
                   "https://github.com/someone/sift"))
    (should (equal (repodetails-web-url "https://github.com/jjba23/repodetails.el.git")
                   "https://github.com/jjba23/repodetails.el"))
    (should (equal (repodetails-web-url "ssh://git@codeberg.org/joe/thing.git")
                   "https://codeberg.org/joe/thing"))
    (should (equal (repodetails-web-url "/home/joe/Hacking/sift")
                   "/home/joe/Hacking/sift"))))

(ert-deftest repodetails/a-host-alias-is-the-machine-it-stands-for ()
  "The alias an ssh remote names is looked up in the ssh configuration."
  (let* ((config (make-temp-file "repodetails-test-ssh-config-"))
         (repodetails-ssh-config config))
    (unwind-protect
      (progn
        (with-temp-file config
          (insert "Host *\n  ServerAliveInterval 60\n\n"
                  "Host personal.github.com\n  HostName github.com\n"
                  "  User git\n\n"
                  "Host elsewhere\n  HostName example.org\n"))
        (should (equal (repodetails--ssh-hostname "personal.github.com")
                       "github.com"))
        (should (equal (repodetails--ssh-hostname "elsewhere") "example.org"))
        (should-not (repodetails--ssh-hostname "github.com"))
        (should (equal (repodetails-web-url
                        "git@personal.github.com:someone/example-repo.git")
                       "https://github.com/someone/example-repo")))
      (delete-file config))))

(ert-deftest repodetails/a-date-is-said-the-way-a-person-says-it ()
  (let ((now 1000000000))
    (should (equal (repodetails--ago now now) "now"))
    (should (equal (repodetails--ago (- now 30) now) "now"))
    (should (equal (repodetails--ago (- now 200) now) "3 minutes ago"))
    (should (equal (repodetails--ago (- now 3600) now) "an hour ago"))
    (should (equal (repodetails--ago (- now 40000) now) "11 hours ago"))
    (should (equal (repodetails--ago (- now 2000000) now) "23 days ago"))
    (should (equal (repodetails--ago (- now 20000000) now) "8 months ago"))
    (should (equal (repodetails--ago (+ now 86400) now) "in a day"))))

(ert-deftest repodetails/a-setting-is-part-of-what-a-description-is ()
  "The cache of descriptions is by repository, commit and settings."
  (let ((repository (list :name "alpha" :directory "/repos/alpha/" :head "abc"))
        (repodetails-show-art t))
    (let ((with-art (repodetails--cache-key repository)))
      (let ((repodetails-show-art nil))
        (should-not (equal with-art (repodetails--cache-key repository))))
      (let ((repodetails-fields '(project)))
        (should-not (equal with-art (repodetails--cache-key repository))))
      (let ((repodetails-number-of-authors 10))
        (should-not (equal with-art (repodetails--cache-key repository))))))
  ;; A toggle flips its setting, and a count of none puts the standard one
  ;; back rather than asking for none of a thing.
  (let ((repodetails-show-art t))
    (cl-letf (((symbol-function 'repodetails--redescribe) (lambda () nil)))
      (repodetails-toggle-art)
      (should-not repodetails-show-art)
      (repodetails-toggle-art)
      (should repodetails-show-art)))
  (should (equal (repodetails--standard 'repodetails-number-of-authors) 3)))

(ert-deftest repodetails/the-screen-has-a-mode-and-keys ()
  (with-temp-buffer
    (repodetails-mode)
    (should (derived-mode-p 'special-mode))
    (should (keymapp repodetails-mode-map))
    (should (eq (key-binding (kbd "n")) 'repodetails-next))
    (should (key-binding (kbd "p")))
    (should (eq (key-binding (kbd "TAB")) 'repodetails-toggle))
    (should (key-binding (kbd "RET")))
    (should (eq (key-binding (kbd "o")) 'repodetails-dired))
    (should (eq (key-binding (kbd "b")) 'repodetails-browse))
    ;; `g' is the one the screen inherits, and what it reverts is this module.
    (should (eq (key-binding (kbd "g")) 'revert-buffer))
    (should (eq revert-buffer-function 'repodetails--revert))
    (should (eq (key-binding (kbd "q")) 'quit-window))))

(ert-deftest repodetails/the-screen-draws-a-block-and-folds-it ()
  (let ((first (list :name "alpha" :directory "/repos/alpha/" :status 'done
                     :text (propertize "  Project: alpha\n" 'face 'shadow)
                     :time nil))
        (second (list :name "beta" :directory "/repos/beta/" :status 'failed
                      :message "no commits" :time nil)))
    (let ((buffer (generate-new-buffer "*repodetails test*")))
      (unwind-protect
        (with-current-buffer buffer
          (repodetails-mode)
          (setq repodetails--repositories (list first second)
                repodetails-directories '("/repos"))
          (repodetails--render)
          ;; Every repository is a heading, what was described is under it,
          ;; and what could not be is why.
          (should (equal (buffer-substring-no-properties (point-min)
                                                         (line-end-position))
                         "repodetails · 2 repositories in /repos"))
          (should (string-match-p "^▾ alpha$" (buffer-string)))
          (should (string-match-p "Project: alpha" (buffer-string)))
          (should (string-match-p "^  no commits$" (buffer-string)))
          ;; The heading and the block are the repository, so a key pressed
          ;; anywhere in it knows which one.
          (goto-char (point-min))
          (repodetails-next)
          (should (equal (plist-get (repodetails--repository-at-point) :name)
                         "alpha"))
          (forward-line 2)
          (should (equal (plist-get (repodetails--repository-at-point) :name)
                         "alpha"))
          ;; Folding it leaves the heading and takes the rest away.
          (repodetails-toggle)
          (should (string-match-p "^▸ alpha$" (buffer-string)))
          (should-not (string-match-p "Project: alpha" (buffer-string)))
          (should (equal (plist-get (repodetails--repository-at-point) :name)
                         "alpha")))
        (kill-buffer buffer)))))

(ert-deftest repodetails/the-screen-walks-its-repositories ()
  (let ((buffer (generate-new-buffer "*repodetails test*")))
    (unwind-protect
      (with-current-buffer buffer
        (repodetails-mode)
        (setq repodetails--repositories
              (mapcar (lambda (name)
                        (list :name name :directory (format "/repos/%s/" name)
                              :status 'done :text "  text\n"))
                      '("alpha" "beta" "gamma"))
              repodetails-directories '("/repos"))
        (repodetails--render)
        (goto-char (point-min))
        (dolist (name '("alpha" "beta" "gamma"))
          (repodetails-next)
          (should (equal (plist-get (repodetails--repository-at-point) :name)
                         name)))
        ;; The last is the last: walking past it stays there.
        (repodetails-next)
        (should (equal (plist-get (repodetails--repository-at-point) :name)
                       "gamma"))
        (repodetails-previous)
        (should (equal (plist-get (repodetails--repository-at-point) :name)
                       "beta")))
      (kill-buffer buffer))))

(ert-deftest repodetails/the-filter-shows-only-what-matches ()
  (with-temp-buffer
    (repodetails-mode)
    (setq repodetails--repositories
          (mapcar (lambda (name)
                    (list :name name :directory (format "/repos/%s/" name)
                          :status 'done :text "  text\n"))
                  '("alpha" "beta.el" "gamma.el")))
    (let ((repodetails--filter "et"))
      (should (equal (mapcar (lambda (one) (plist-get one :name))
                             (repodetails--shown))
                     '("beta.el"))))
    (let ((repodetails--filter nil))
      (should (= 3 (length (repodetails--shown)))))))

(ert-deftest repodetails/a-repository-is-described-once-a-session ()
  "What was described in this session is not described again."
  (let ((repodetails--cache (make-hash-table :test #'equal)))
    (with-temp-buffer
      (repodetails-mode)
      (setq repodetails--repositories
            (list (list :name "alpha" :directory "/repos/alpha/"
                        :head "abc" :status 'pending)))
      (puthash (repodetails--cache-key (car repodetails--repositories))
               "  the description\n" repodetails--cache)
      (repodetails--describe)
      (should (equal (plist-get (repodetails--repository "/repos/alpha/") :text)
                     "  the description\n"))
      (should (equal (plist-get (repodetails--repository "/repos/alpha/") :status)
                     'done))
      ;; And nothing was started: the queue is empty and no process is here.
      (should-not repodetails--queue)
      (should-not repodetails--running))))

(ert-deftest repodetails/one-project-is-a-screen-of-its-own ()
  "A screen of one repository draws it, named in the buffer and in the header."
  (skip-unless (executable-find "git"))
  (repodetails-test--with-repositories '("alpha/" "beta/")
    (let* ((repository (expand-file-name "alpha/" root)))
      (repodetails-test--git-init repository)
      (repodetails-project repository)
      (let ((buffer (get-buffer "*repodetails: alpha*")))
        (unwind-protect
          (with-current-buffer buffer
            (should (derived-mode-p 'repodetails-mode))
            (should (equal repodetails--only
                           (repodetails--toplevel repository)))
            ;; One repository, and not the ones beside it: no reading was
            ;; started to find the others, and none of them is on the
            ;; screen.
            (should (equal (mapcar (lambda (one) (plist-get one :name))
                                   repodetails--repositories)
                           '("alpha")))
            (should-not repodetails--reader)
            ;; The header is the repository, rather than a count of them.
            (should (equal (buffer-substring-no-properties (point-min)
                                                           (line-end-position))
                           (format "repodetails · alpha · %s"
                                   (abbreviate-file-name
                                    (directory-file-name repodetails--only)))))
            ;; And the keys that would do nothing with one are not named.
            (should-not (string-match-p
                         "s order"
                         (buffer-substring-no-properties (point-min) (point-max)))))
          (kill-buffer buffer))))))

(ert-deftest repodetails/the-project-is-the-repository-point-is-in ()
  "What `repodetails-project' asks about by default is the block or the project at point."
  (with-temp-buffer
    (repodetails-mode)
    (setq repodetails--repositories
          (list (list :name "alpha" :directory "/repos/alpha/" :status 'done
                      :text "  text\n")))
    (repodetails--render)
    (goto-char (point-min))
    (repodetails-next)
    (should (equal (repodetails--project-directory) "/repos/alpha/"))))

(ert-deftest repodetails/a-directory-that-is-not-a-repository-is-refused ()
  "A screen of one is a description, and a directory with no description has none."
  (skip-unless (executable-find "git"))
  (repodetails-test--with-repositories '("plain")
    (should-error (repodetails-project (expand-file-name "plain/" root))
      :type 'user-error)))

(ert-deftest repodetails/the-one-screen-is-asked-again-not-the-fleet ()
  "`g' on a screen of one describes it, and starts no reading."
  (skip-unless (executable-find "git"))
  (repodetails-test--with-repositories '("alpha/" "beta/")
    (let* ((repository (expand-file-name "alpha/" root)))
      (repodetails-test--git-init repository)
      (repodetails-project repository)
      (let ((buffer (get-buffer "*repodetails: alpha*")))
        (unwind-protect
          (with-current-buffer buffer
            (repodetails-refresh)
            (should-not repodetails--reader)
            (should (equal (mapcar (lambda (one) (plist-get one :name))
                                   repodetails--repositories)
                           '("alpha"))))
          (kill-buffer buffer))))))

(provide 'repodetails-test)
;;; repodetails-test.el ends here
