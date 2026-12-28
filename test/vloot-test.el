;;; vloot-test.el --- The fleet screen, and what it reads  -*- lexical-binding: t -*-

;; SPDX-License-Identifier: MIT
;; Copyright © Josep Bigorra <jjbigorra@gmail.com>

;;; Commentary:

;; What the reading says in records, what a repository is asked, how the
;; screen is drawn and what its keys do.  A test that needs `git' says so and
;; is skipped where there is none; nothing here runs `onefetch' itself, which
;; is replaced by something that answers at once.
;;
;;   maak test

;;; Code:

(require 'cl-lib)
(require 'ert)
(require 'seq)
(require 'subr-x)

(add-to-list 'load-path
             (expand-file-name ".." (file-name-directory (file-truename load-file-name))))
(require 'vloot)

(defun vloot-test--temp-directory ()
  "Return a new empty temporary directory."
  (make-temp-file "vloot-test-project-" t))

;;
;; ====== The fleet: every repository, as the program describes it ======
;;

(defmacro vloot-test--with-repositories (names &rest body)
  "Run BODY with `root' holding directories NAMES, some of them repositories.

A name ending in `/' is a repository with a `.git' directory in it, a name
ending in `!' is one with a `.git' file, as a worktree keeps, and a plain
name is a directory that is not a repository at all."
  (declare (indent 1))
  `(let ((root (file-name-as-directory (vloot-test--temp-directory))))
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
         (let ((vloot-directories (list root)))
           ,@body))
       (delete-directory root t))))

(defun vloot-test--git-init (directory)
  "Make DIRECTORY a repository git itself agrees is one.

The fixtures above make the `.git' a checkout has, which is all the reading
looks for; a question git is asked -- what the root of the repository is --
is answered only by a repository git initialised."
  (call-process "git" nil nil nil "-C" directory "init" "-q"))

(ert-deftest vloot/what-the-reading-says-is-read-in-records ()
  "The records are pairs of NUL-ended fields, and a field may arrive alone."
  (let ((answer (vloot--split-records
                 "/repos/alpha/\0abc 100\0/repos/beta/\0\0")))
    ;; The repository with no commit is a record with an empty revision.
    (should (equal (car answer)
                   '(("/repos/alpha/" . "abc 100") ("/repos/beta/" . ""))))
    (should (equal (cdr answer) "")))
  ;; The answer is a pipe and says what it has when it has it: a directory
  ;; whose revision has not arrived yet is kept and read again, not dropped.
  (let* ((first (vloot--split-records "/repos/alpha/\0"))
         (second (vloot--split-records (concat (cdr first) "\0"))))
    (should-not (car first))
    (should (equal (cdr first) "/repos/alpha/\0"))
    (should (equal (car second) '(("/repos/alpha/" . ""))))
    (should (equal (cdr second) "")))
  (let* ((first (vloot--split-records "/repos/al"))
         (second (vloot--split-records (concat (cdr first) "pha/\0abc 1")))
         (third (vloot--split-records (concat (cdr second) "00\0"))))
    (should-not (car first))
    (should-not (car second))
    (should (equal (car third) '(("/repos/alpha/" . "abc 100"))))
    (should (equal (cdr third) ""))))

(ert-deftest vloot/the-directories-are-read-in-the-background ()
  "The screen opens at once, and what is under the directories arrives after it."
  (skip-unless (and (executable-find "sh") (executable-find "git")))
  (vloot-test--with-repositories '("alpha/" "beta!" "gamma" ".hidden/")
    ;; `true' stands in for onefetch: what is being checked is the reading,
    ;; and a program that says nothing says it quickly.
    (let ((buffer (generate-new-buffer "*vloot test*"))
          (vloot-executable "true"))
      (unwind-protect
        (with-current-buffer buffer
          (vloot-mode)
          (vloot--read)
          ;; Nothing was waited for: the screen is drawn and the reading is
          ;; still going on, with no repository on it yet.
          (vloot--render)
          (should (process-live-p vloot--reader))
          (should-not vloot--repositories)
          (should (string-match-p "reading the repositories" (buffer-string)))
          (let ((waited 0))
            (while (and (process-live-p vloot--reader) (< waited 100))
              (accept-process-output nil 0.1)
              (setq waited (1+ waited))))
          ;; What has a `.git' is a repository, a directory or the file a
          ;; worktree keeps, and a repository with no commit has no date.
          (should (equal (mapcar (lambda (repository) (plist-get repository :name))
                                 vloot--repositories)
                         '("alpha" "beta")))
          (should (equal (mapcar (lambda (repository) (plist-get repository :head))
                                 vloot--repositories)
                         '(nil nil))))
        (kill-buffer buffer)))))

(ert-deftest vloot/a-repository-is-shown-by-name-or-by-its-last-change ()
  (let ((repositories (list (list :name "beta" :time 300)
                            (list :name "alpha" :time 200)
                            (list :name "gamma" :time nil))))
    (let ((vloot-order 'name))
      (should (equal (mapcar (lambda (one) (plist-get one :name))
                             (vloot--in-order (copy-sequence repositories)))
                     '("alpha" "beta" "gamma"))))
    (let ((vloot-order 'recent))
      ;; Newest first, and a repository with no commit yet -- no date to be
      ;; new by -- comes last rather than first.
      (should (equal (mapcar (lambda (one) (plist-get one :name))
                             (vloot--in-order (copy-sequence repositories)))
                     '("beta" "alpha" "gamma"))))))

(ert-deftest vloot/a-description-keeps-the-colours-and-loses-the-codes ()
  "What onefetch printed comes back as text, with its colours as faces."
  (let ((described (vloot--described
                    "\e[?7l\e[35;1mexample-repo\e[0m \e[38;2;192;101;219m●\e[0m\e[?7h\n")))
    (should (equal described "example-repo ●\n"))
    ;; The title is the language's colour, bold, as onefetch prints it.
    (should (equal (get-text-property 0 'face described)
                   '(ansi-color-bold (:foreground "magenta3"))))
    ;; And a chip is the language's own colour, in true colours.
    (should (equal (get-text-property (string-match "●" described) 'face described)
                   '(:foreground "#C065DB")))))

(ert-deftest vloot/a-remote-names-the-page-it-is-at ()
  "Every way a remote is written names one page, and a path names none."
  ;; Without the reader's own ssh config, which may alias github.com.
  (let ((vloot-ssh-config "/nonexistent/vloot-test-ssh-config"))
    (should (equal (vloot-web-url "git@github.com:someone/sift.git")
                   "https://github.com/someone/sift"))
    (should (equal (vloot-web-url "https://github.com/o2sh/onefetch.git")
                   "https://github.com/o2sh/onefetch"))
    (should (equal (vloot-web-url "ssh://git@codeberg.org/joe/thing.git")
                   "https://codeberg.org/joe/thing"))
    (should (equal (vloot-web-url "/home/joe/Hacking/sift")
                   "/home/joe/Hacking/sift"))))

(ert-deftest vloot/a-host-alias-is-the-machine-it-stands-for ()
  "The alias an ssh remote names is looked up in the ssh configuration."
  (let* ((config (make-temp-file "vloot-test-ssh-config-"))
         (vloot-ssh-config config))
    (unwind-protect
      (progn
        (with-temp-file config
          (insert "Host *\n  ServerAliveInterval 60\n\n"
                  "Host personal.github.com\n  HostName github.com\n"
                  "  User git\n\n"
                  "Host elsewhere\n  HostName example.org\n"))
        (should (equal (vloot--ssh-hostname "personal.github.com")
                       "github.com"))
        (should (equal (vloot--ssh-hostname "elsewhere") "example.org"))
        (should-not (vloot--ssh-hostname "github.com"))
        (should (equal (vloot-web-url
                        "git@personal.github.com:someone/example-repo.git")
                       "https://github.com/someone/example-repo")))
      (delete-file config))))

(ert-deftest vloot/a-date-is-said-the-way-onefetch-says-it ()
  (let ((now 1000000000))
    (should (equal (vloot--ago now now) "now"))
    (should (equal (vloot--ago (- now 30) now) "now"))
    (should (equal (vloot--ago (- now 200) now) "3 minutes ago"))
    (should (equal (vloot--ago (- now 3600) now) "an hour ago"))
    (should (equal (vloot--ago (- now 40000) now) "11 hours ago"))
    (should (equal (vloot--ago (- now 2000000) now) "23 days ago"))
    (should (equal (vloot--ago (- now 20000000) now) "8 months ago"))
    (should (equal (vloot--ago (+ now 86400) now) "in a day"))))

(ert-deftest vloot/what-onefetch-refuses-is-said-in-one-line ()
  "The reason is the last thing onefetch said, not the whole report."
  (should (equal (vloot--reason
                  1 (concat "Error: Failed to traverse Git commit history\n\n"
                            "Caused by:\n    Branch 'refs/heads/trunk' does not have"
                            " any commits\n")
                  "")
                 "Branch 'refs/heads/trunk' does not have any commits"))
  (should (equal (vloot--reason 1 "" "") "onefetch exited with 1")))

(ert-deftest vloot/the-arguments-are-onefetch-s-own ()
  "An option is set, replaced, and taken out again, in onefetch's own order."
  (let ((vloot-arguments '("--true-color" "always")))
    (vloot--set-option "--number-of-authors" '("5"))
    (should (equal vloot-arguments
                   '("--true-color" "always" "--number-of-authors" "5")))
    (vloot--set-option "--number-of-authors" '("2"))
    (should (equal vloot-arguments
                   '("--true-color" "always" "--number-of-authors" "2")))
    ;; A count of none is not asked for: the option goes, and onefetch's own
    ;; default is what answers.
    (vloot--set-option "--number-of-authors" nil)
    (should (equal vloot-arguments '("--true-color" "always")))
    ;; A list-valued option keeps its values together, and reading it back
    ;; stops at the next flag.
    (vloot--set-option "--disabled-fields" '("authors" "url"))
    (vloot-toggle-flag "--no-art")
    (should (equal (vloot--option-values "--disabled-fields")
                   '("authors" "url")))
    (vloot-toggle-flag "--no-art")
    (should-not (member "--no-art" vloot-arguments))))

(ert-deftest vloot/the-screen-has-a-mode-and-keys ()
  (with-temp-buffer
    (vloot-mode)
    (should (derived-mode-p 'special-mode))
    (should (keymapp vloot-mode-map))
    (should (eq (key-binding (kbd "n")) 'vloot-next))
    (should (key-binding (kbd "p")))
    (should (eq (key-binding (kbd "TAB")) 'vloot-toggle))
    (should (key-binding (kbd "RET")))
    (should (eq (key-binding (kbd "o")) 'vloot-dired))
    (should (eq (key-binding (kbd "b")) 'vloot-browse))
    ;; `g' is the one the screen inherits, and what it reverts is this module.
    (should (eq (key-binding (kbd "g")) 'revert-buffer))
    (should (eq revert-buffer-function 'vloot--revert))
    (should (eq (key-binding (kbd "q")) 'quit-window))))

(ert-deftest vloot/the-screen-draws-a-block-and-folds-it ()
  (let ((first (list :name "alpha" :directory "/repos/alpha/" :status 'done
                     :text (vloot--described "\e[35;1mProject\e[0m: alpha\n")
                     :time nil))
        (second (list :name "beta" :directory "/repos/beta/" :status 'failed
                      :message "no commits" :time nil)))
    (let ((buffer (generate-new-buffer "*vloot test*")))
      (unwind-protect
        (with-current-buffer buffer
          (vloot-mode)
          (setq vloot--repositories (list first second)
                vloot-directories '("/repos"))
          (vloot--render)
          ;; Every repository is a heading, what onefetch said is under it,
          ;; and what it would not say is why.
          (should (equal (buffer-substring-no-properties (point-min)
                                                         (line-end-position))
                         "onefetch · 2 repositories in /repos"))
          (should (string-match-p "^▾ alpha$" (buffer-string)))
          (should (string-match-p "Project: alpha" (buffer-string)))
          (should (string-match-p "^  no commits$" (buffer-string)))
          ;; The heading and the block are the repository, so a key pressed
          ;; anywhere in it knows which one.
          (goto-char (point-min))
          (vloot-next)
          (should (equal (plist-get (vloot--repository-at-point) :name)
                         "alpha"))
          (forward-line 2)
          (should (equal (plist-get (vloot--repository-at-point) :name)
                         "alpha"))
          ;; Folding it leaves the heading and takes the rest away.
          (vloot-toggle)
          (should (string-match-p "^▸ alpha$" (buffer-string)))
          (should-not (string-match-p "Project: alpha" (buffer-string)))
          (should (equal (plist-get (vloot--repository-at-point) :name)
                         "alpha")))
        (kill-buffer buffer)))))

(ert-deftest vloot/the-screen-walks-its-repositories ()
  (let ((buffer (generate-new-buffer "*vloot test*")))
    (unwind-protect
      (with-current-buffer buffer
        (vloot-mode)
        (setq vloot--repositories
              (mapcar (lambda (name)
                        (list :name name :directory (format "/repos/%s/" name)
                              :status 'done :text "  text\n"))
                      '("alpha" "beta" "gamma"))
              vloot-directories '("/repos"))
        (vloot--render)
        (goto-char (point-min))
        (dolist (name '("alpha" "beta" "gamma"))
          (vloot-next)
          (should (equal (plist-get (vloot--repository-at-point) :name)
                         name)))
        ;; The last is the last: walking past it stays there.
        (vloot-next)
        (should (equal (plist-get (vloot--repository-at-point) :name)
                       "gamma"))
        (vloot-previous)
        (should (equal (plist-get (vloot--repository-at-point) :name)
                       "beta")))
      (kill-buffer buffer))))

(ert-deftest vloot/the-filter-shows-only-what-matches ()
  (with-temp-buffer
    (vloot-mode)
    (setq vloot--repositories
          (mapcar (lambda (name)
                    (list :name name :directory (format "/repos/%s/" name)
                          :status 'done :text "  text\n"))
                  '("alpha" "beta.el" "gamma.el")))
    (let ((vloot--filter "et"))
      (should (equal (mapcar (lambda (one) (plist-get one :name))
                             (vloot--shown))
                     '("beta.el"))))
    (let ((vloot--filter nil))
      (should (= 3 (length (vloot--shown)))))))

(ert-deftest vloot/a-repository-is-asked-about-once ()
  "What was described in this session is not asked for again."
  (let ((vloot--cache (make-hash-table :test #'equal))
        (vloot-executable "true"))
    (with-temp-buffer
      (vloot-mode)
      (setq vloot--repositories
            (list (list :name "alpha" :directory "/repos/alpha/"
                        :head "abc" :status 'pending)))
      (puthash (vloot--cache-key (car vloot--repositories))
               "  the description\n" vloot--cache)
      (vloot--describe)
      (should (equal (plist-get (vloot--repository "/repos/alpha/") :text)
                     "  the description\n"))
      (should (equal (plist-get (vloot--repository "/repos/alpha/") :status)
                     'done))
      ;; And nothing was started: the queue is empty and no process is here.
      (should-not vloot--queue)
      (should-not vloot--running))))

(ert-deftest vloot/one-project-is-a-screen-of-its-own ()
  "`C-c w O' draws one repository, named in the buffer and in the header."
  (skip-unless (executable-find "git"))
  (vloot-test--with-repositories '("alpha/" "beta/")
    (let* ((repository (expand-file-name "alpha/" root))
           (vloot-executable "true"))
      (vloot-test--git-init repository)
      (vloot-project repository)
      (let ((buffer (get-buffer "*vloot: alpha*")))
        (unwind-protect
          (with-current-buffer buffer
            (should (derived-mode-p 'vloot-mode))
            (should (equal vloot--only
                           (vloot--toplevel repository)))
            ;; One repository, and not the ones beside it: no reading was
            ;; started to find the others, and none of them is on the
            ;; screen.
            (should (equal (mapcar (lambda (one) (plist-get one :name))
                                   vloot--repositories)
                           '("alpha")))
            (should-not vloot--reader)
            ;; The header is the repository, rather than a count of them.
            (should (equal (buffer-substring-no-properties (point-min)
                                                           (line-end-position))
                           (format "onefetch · alpha · %s"
                                   (abbreviate-file-name
                                    (directory-file-name vloot--only)))))
            ;; And the keys that would do nothing with one are not named.
            (should-not (string-match-p
                         "s order"
                         (buffer-substring-no-properties (point-min) (point-max)))))
          (kill-buffer buffer))))))

(ert-deftest vloot/the-project-is-the-repository-point-is-in ()
  "What `C-c w O' asks about by default is the block or the project at point."
  (with-temp-buffer
    (vloot-mode)
    (setq vloot--repositories
          (list (list :name "alpha" :directory "/repos/alpha/" :status 'done
                      :text "  text\n")))
    (vloot--render)
    (goto-char (point-min))
    (vloot-next)
    (should (equal (vloot--project-directory) "/repos/alpha/"))))

(ert-deftest vloot/a-directory-that-is-not-a-repository-is-refused ()
  "A screen of one is a description, and a directory with no description has none."
  (skip-unless (executable-find "git"))
  (vloot-test--with-repositories '("plain")
    (let ((vloot-executable "true"))
      (should-error (vloot-project (expand-file-name "plain/" root))
        :type 'user-error))))

(ert-deftest vloot/the-one-screen-is-asked-again-not-the-fleet ()
  "`g' on a screen of one asks about it, and starts no reading."
  (skip-unless (executable-find "git"))
  (vloot-test--with-repositories '("alpha/" "beta/")
    (let* ((repository (expand-file-name "alpha/" root))
           (vloot-executable "true"))
      (vloot-test--git-init repository)
      (vloot-project repository)
      (let ((buffer (get-buffer "*vloot: alpha*")))
        (unwind-protect
          (with-current-buffer buffer
            (vloot-refresh)
            (should-not vloot--reader)
            (should (equal (mapcar (lambda (one) (plist-get one :name))
                                   vloot--repositories)
                           '("alpha"))))
          (kill-buffer buffer))))))

(provide 'vloot-test)
;;; vloot-test.el ends here
