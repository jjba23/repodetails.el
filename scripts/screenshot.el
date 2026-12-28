;;; screenshot.el --- Draw the fleet into a picture for the readme  -*- lexical-binding: t -*-

;; SPDX-License-Identifier: MIT
;; Copyright © Josep Bigorra <jjbigorra@gmail.com>

;;; Commentary:
;;
;; `scripts/screenshot.el' draws the screen `M-x repodetails' draws, for the
;; readme to show it: three repositories of its own making -- one of Rust and
;; Scheme, one of Emacs Lisp and one of Python and Shell -- are written with
;; a history, a manifest, a licence and a few files, the fleet is read and
;; drawn by the package itself, and what the buffer holds, faces and all, is
;; written as an SVG file.
;;
;;   emacs -Q --batch -L . -l scripts/screenshot.el
;;   magick docs/fleet.svg docs/fleet.png
;;
;; The first writes `docs/fleet.svg' and the second turns it into the PNG the
;; readme shows, which is the one a forge renders everywhere.  `maak
;; screenshot' runs both.
;;
;; The demo fleet is written into `~/repodetails-demo' while the picture is
;; being drawn and is removed when the script is done.  The script refuses to
;; start when that directory is already there: it is not the script's to
;; empty.

;;; Code:

(require 'cl-lib)
(require 'subr-x)
(require 'repodetails)

(defconst repodetails-screenshot--directory
  (expand-file-name ".." (file-name-directory (file-truename load-file-name)))
  "The directory the package is in.")

(defconst repodetails-screenshot--demo
  (expand-file-name "~/repodetails-demo")
  "The directory the demo fleet is drawn from, and removed from.")

(defconst repodetails-screenshot--mit
  (concat "MIT License\n\n"
          "Copyright (c) 2026 Josep Bigorra\n\n"
          "Permission is hereby granted, free of charge, to any person obtaining a\n"
          "copy of this software and associated documentation files (the\n"
          "\"Software\"), to deal in the Software without restriction, including\n"
          "without limitation the rights to use, copy, modify, merge, publish,\n"
          "distribute, sublicense, and/or sell copies of the Software, and to permit\n"
          "persons to whom the Software is furnished to do so, subject to the\n"
          "following conditions:\n\n"
          "The above copyright notice and this permission notice shall be included\n"
          "in all copies or substantial portions of the Software.\n")
  "The licence of the demo repositories that are MIT licensed.")

(defconst repodetails-screenshot--gpl
  (concat "GNU GENERAL PUBLIC LICENSE\n"
          "Version 3, 29 June 2007\n\n"
          "This program is free software: you can redistribute it and/or modify it\n"
          "under the terms of the GNU General Public License as published by the\n"
          "Free Software Foundation, either version 3 of the License, or (at your\n"
          "option) any later version.\n")
  "The licence of the demo repository that is GPL licensed.")

;;;
;;; ====== Writing a repository ======
;;;

(defun repodetails-screenshot--git (directory &rest arguments)
  "Run git in DIRECTORY with ARGUMENTS, and return what it said.

The machine's own git configuration is not read: a demo repository should
not depend on whether its author signs commits or which branch one names."
  (with-temp-buffer
    (let ((default-directory (file-name-as-directory directory))
          (process-environment
           (append (list "GIT_CONFIG_GLOBAL=/dev/null" "GIT_CONFIG_NOSYSTEM=1")
                   process-environment)))
      (apply #'call-process "git" nil t nil
             (append (list "-c" "commit.gpgsign=false") arguments))
      (buffer-string))))

(defun repodetails-screenshot--write (file contents)
  "Write CONTENTS into FILE, making the directories on the way to it."
  (make-directory (file-name-directory file) t)
  (with-temp-file file (insert contents)))

(defun repodetails-screenshot--change (directory author when message files)
  "Write FILES into DIRECTORY and commit them as AUTHOR, dated WHEN.

MESSAGE is what the commit says, FILES an alist of the names the change
writes and what it writes into them, AUTHOR a (NAME . ADDRESS) pair and WHEN
seconds since the epoch."
  (dolist (file files)
    (repodetails-screenshot--write (expand-file-name (car file) directory)
                                   (cdr file)))
  (repodetails-screenshot--git directory "add" "--all")
  (let ((default-directory (file-name-as-directory directory))
        (process-environment
         (append (list (format "GIT_AUTHOR_DATE=@%d +0000" when)
                       (format "GIT_COMMITTER_DATE=@%d +0000" when)
                       "GIT_CONFIG_GLOBAL=/dev/null"
                       "GIT_CONFIG_NOSYSTEM=1")
                 process-environment)))
    (call-process "git" nil nil nil
                  "-c" "commit.gpgsign=false"
                  "-c" (format "user.name=%s" (car author))
                  "-c" (format "user.email=%s" (cdr author))
                  "commit" "-q" "-m" message)))

(defun repodetails-screenshot--many (template from to)
  "Return TEMPLATE, a string, with every %d filled with FROM..TO, one a line."
  (mapconcat (lambda (number)
               (replace-regexp-in-string "%d" (number-to-string number) template t t))
             (number-sequence from to) "\n"))

;;;
;;; ====== The demo repositories ======
;;;

(defun repodetails-screenshot--harbour (root now)
  "Write `harbour' under ROOT: Rust and Scheme, with NOW as the clock."
  (let* ((directory (expand-file-name "harbour/" root))
         (josep (cons "Josep Bigorra" "jjbigorra@gmail.com"))
         (ada (cons "Ada Lovelace" "ada@example.org"))
         (day 86400)
         (cargo (concat "[package]\nname = \"harbour\"\nversion = \"0.3.1\"\n"
                        "edition = \"2021\"\n"
                        "description = \"A port authority for small static sites: "
                        "it watches a directory and serves it\"\n"
                        "license = \"MIT\"\n\n"
                        "[dependencies]\ngio = \"0.20\"\nglib = \"0.20\"\n"
                        "serde = \"1.0\"\ntoml = \"0.8\"\n"))
         (readme (concat "#+title: harbour\n"
                         "#+subtitle: a small port authority for static sites\n"))
         (readme-long
          (concat readme "\nIt serves a directory of files, and it watches that "
                  "directory\nso that a change is a reload rather than a "
                  "restart.\n"))
         (readme-tagged
          (concat readme-long "\n* 0.3.1\n\n- say which port is being served\n"
                  "- a template that is not there is a 404\n"))
         (settings (concat "fn setting_%d(manifest: &str) -> Option<&str> {\n"
                           "    manifest.lines().find(|l| l.starts_with(\"s%d\"))\n"
                           "}\n"))
         (main (concat "//! harbour -- serve a directory as a site.\n\n"
                       "mod route;\nmod serve;\nmod watcher;\n\n"
                       "fn main() {\n"
                       "    let manifest = std::fs::read_to_string(\"harbour.toml\");\n"
                       "    println!(\"{}\", manifest.unwrap_or_default().len());\n"
                       "}\n\n"
                       (repodetails-screenshot--many settings 1 10)))
         (main-two
          (concat "//! harbour -- serve a directory as a site.\n\n"
                  "mod route;\nmod serve;\nmod watcher;\n\n"
                  "fn main() {\n"
                  "    let manifest = std::fs::read_to_string(\"harbour.toml\");\n"
                  "    println!(\"{}\", manifest.unwrap_or_default().len());\n"
                  "    let _ = watcher::Watcher::new(\"site\");\n}\n\n"
                  (repodetails-screenshot--many settings 1 10)))
         (head (concat "//! The small server that answers a request with a file.\n\n"
                       "use std::io::Write;\n\n"
                       "pub fn answer(path: &str) -> Vec<u8> {\n"
                       "    let body = std::fs::read(path).unwrap_or_default();\n"
                       "    let mut out = b\"HTTP/1.1 200 OK\\r\\n\".to_vec();\n"
                       "    out.write_all(&body).unwrap();\n    out\n}\n\n"))
         (headers (concat "pub fn header_%d(path: &str) -> String {\n"
                          "    format!(\"X-Port-%d: {}\", path.len())\n"
                          "}\n"))
         (serve (concat head (repodetails-screenshot--many headers 1 14)))
         (serve-two
          (concat head
                  "pub fn listening(port: u16) {\n"
                  "    println!(\"harbour is listening on {}\", port);\n}\n\n"
                  (repodetails-screenshot--many headers 1 14)))
         (route
          (concat "//! Which file a path names.\n\n"
                  "pub fn lookup(path: &str) -> &str {\n"
                  "    let trimmed = path.trim_start_matches('/');\n"
                  "    if trimmed.is_empty() { \"index.html\" } else { trimmed }\n"
                  "}\n\n"
                  (repodetails-screenshot--many
                   (concat "pub fn alias_%d(path: &str) -> String {\n"
                           "    format!(\"/{}/%d\", path)\n"
                           "}\n")
                   1 8)))
         (page (concat "(define (page-%d values)\n"
                       "  (render '(\"page %d\" title body) values))\n"))
         (template
          (concat ";;; template.scm --- the templates a site is written in\n\n"
                  ";; A template is a list of forms, and a form is either\n"
                  ";; text or a key to fill in.\n\n"
                  "(define (render template values)\n"
                  "  (map (lambda (form)\n"
                  "         (if (string? form) form (assoc-ref values form)))\n"
                  "       template))\n\n"
                  (repodetails-screenshot--many page 1 9)))
         (template-two
          (concat ";;; template.scm --- the templates a site is written in\n\n"
                  "(define (render template values)\n"
                  "  (map (lambda (form)\n"
                  "         (if (string? form) form (or (assoc-ref values form) \"\")))\n"
                  "       template))\n\n"
                  "(define (render-or-404 template values)\n"
                  "  (if (null? template) \"not found\" (render template values)))\n\n"
                  (repodetails-screenshot--many
                   (concat "(define (page-%d values)\n"
                           "  (render-or-404 '(\"page %d\" title body) values))\n")
                   1 9)))
         (watcher
          (concat "//! A watcher is a loop, a clock and a set of paths.\n\n"
                  "use std::path::PathBuf;\n\n"
                  "pub struct Watcher {\n    pub paths: Vec<PathBuf>,\n}\n\n"
                  "impl Watcher {\n"
                  "    pub fn new(path: &str) -> Self {\n"
                  "        Watcher { paths: vec![PathBuf::from(path)] }\n    }\n"
                  "}\n\n"
                  (repodetails-screenshot--many
                   (concat "pub fn tick_%d(watcher: &Watcher) -> usize {\n"
                           "    watcher.paths.len() + %d\n}\n")
                   1 12)))
         (watcher-two
          (concat "//! A watcher is a loop, a clock and a set of paths.\n\n"
                  "use std::path::PathBuf;\n\n"
                  "pub struct Watcher {\n    pub paths: Vec<PathBuf>,\n}\n\n"
                  "impl Watcher {\n"
                  "    pub fn new(path: &str) -> Self {\n"
                  "        let mut paths = vec![PathBuf::from(path)];\n"
                  "        paths.push(PathBuf::from(path).join(\"index.html\"));\n"
                  "        Watcher { paths }\n    }\n"
                  "}\n\n"
                  (repodetails-screenshot--many
                   (concat "pub fn tick_%d(watcher: &Watcher) -> usize {\n"
                           "    watcher.paths.len() + %d\n}\n")
                   1 12)))
         (ports
          (concat ";;; ports.scm --- where a site is served from\n\n"
                  "(define (port-of config)\n"
                  "  (or (assoc-ref config 'port) 8080))\n\n"
                  (repodetails-screenshot--many
                   (concat "(define (port-check-%d port)\n"
                           "  (and (integer? port) (< port 65536)))\n")
                   1 8)))
         (start-files (list (cons "Cargo.toml" cargo)
                            (cons "README.org" readme)
                            (cons "LICENSE" repodetails-screenshot--mit)
                            (cons "src/main.rs" main)))
         (tag-files (list (cons "Cargo.toml" cargo)
                          (cons "README.org" readme-tagged))))
    (make-directory directory t)
    (repodetails-screenshot--git directory "init" "-q" "--initial-branch=trunk")
    (repodetails-screenshot--change directory josep (- now (* 24 day))
                                    "Start the port authority"
                                    start-files)
    (repodetails-screenshot--change directory josep (- now (* 23 day))
                                    "Serve a directory as it is"
                                    (list (cons "src/serve.rs" serve)))
    (repodetails-screenshot--change directory ada (- now (* 21 day))
                                    "Route a request by its path"
                                    (list (cons "src/route.rs" route)))
    (repodetails-screenshot--change directory josep (- now (* 19 day))
                                    "Let Scheme write the templates"
                                    (list (cons "scheme/template.scm" template)))
    (repodetails-screenshot--change directory josep (- now (* 17 day))
                                    "Listen for the files to change"
                                    (list (cons "src/watcher.rs" watcher)))
    (repodetails-screenshot--change directory ada (- now (* 15 day))
                                    "Ports are channels, not files"
                                    (list (cons "scheme/ports.scm" ports)))
    (repodetails-screenshot--change directory josep (- now (* 12 day))
                                    "Say what the site is in the readme"
                                    (list (cons "README.org" readme-long)))
    (repodetails-screenshot--change directory josep (- now (* 9 day))
                                    "Read the manifest before anything else"
                                    (list (cons "src/main.rs" main-two)))
    (repodetails-screenshot--change directory ada (- now (* 7 day))
                                    "A template that is not there is a 404"
                                    (list (cons "scheme/template.scm" template-two)))
    (repodetails-screenshot--change directory josep (- now (* 4 day))
                                    "Watch a tree, not a file"
                                    (list (cons "src/watcher.rs" watcher-two)))
    (repodetails-screenshot--change directory josep (- now (* 1 day))
                                    "Say which port is being served"
                                    (list (cons "src/serve.rs" serve-two)))
    (repodetails-screenshot--change directory josep (- now (* 3 3600))
                                    "Prepare 0.3.1"
                                    tag-files)
    (repodetails-screenshot--git directory "tag" "v0.3.1")))

(defun repodetails-screenshot--letters (root now)
  "Write `letters.el' under ROOT: Emacs Lisp, with NOW as the clock."
  (let* ((directory (expand-file-name "letters.el/" root))
         (josep (cons "Josep Bigorra" "jjbigorra@gmail.com"))
         (day 86400)
         (header (concat ";;; letters.el --- Letters, written and sent from Emacs"
                         "  -*- lexical-binding: t -*-\n\n"
                         ";; SPDX-License-Identifier: MIT\n"
                         ";; Copyright © Josep Bigorra <jjbigorra@gmail.com>\n\n"
                         ";; Author: Josep Bigorra <jjbigorra@gmail.com>\n"
                         ";; Version: 1.4.0\n"
                         ";; Package-Requires: ((emacs \"29.1\") (seq \"2.24\"))\n"
                         ";; Keywords: tools, mail\n\n"
                         ";;; Commentary:\n\n"
                         ";; A letter is a buffer, a recipient is a header, and\n"
                         ";; `C-c C-c' puts it on its way.\n\n"
                         ";;; Code:\n\n"
                         "(require 'seq)\n\n"))
         (end "(provide 'letters)\n\n;;; letters.el ends here\n")
         (greet (concat "(defun letters-greet (name)\n"
                        "  \"Return a greeting for NAME.\"\n"
                        "  (format \"Dear %s,\" name))\n\n"))
         (drafts
          (repodetails-screenshot--many
           (concat "(defun letters-draft-%d (recipient)\n"
                   "  \"Write a draft to RECIPIENT, number %d.\"\n"
                   "  (list recipient :number %d))\n\n")
           1 12))
         (fold (concat "(defun letters-fold (body)\n"
                       "  \"Fold BODY at the margin of a letter.\"\n"
                       "  (mapconcat #'identity (seq-partition body 72) \"\\n\"))\n\n"))
         (missing
          (concat "(defun letters-missing (letter)\n"
                  "  \"Return what LETTER still needs before it is sent.\"\n"
                  "  (seq-filter (lambda (field) (null (plist-get letter field)))\n"
                  "              '(subject to body)))\n\n"))
         (drafts-var (concat "(defvar letters-drafts nil\n"
                             "  \"The drafts written in this session.\")\n\n"))
         (send (concat "(defun letters-send (letter)\n"
                       "  \"Send LETTER, once, and return it as sent.\"\n"
                       "  (when-let* ((missing (letters-missing letter)))\n"
                       "    (error \"The letter has no %s\" (car missing)))\n"
                       "  (plist-put letter :sent t))\n\n"))
         (readme "#+title: letters.el\n\nLetters, written and sent from Emacs.\n")
         (readme-final
          (concat readme "\n* 1.4.0\n\n- a letter is sent once\n"))
         (tests (concat ";;; letters-test.el --- what a letter says\n\n"
                        ";;; Commentary:\n\n;; The greeting, and the drafts.\n\n"
                        ";;; Code:\n\n(require 'ert)\n(require 'letters)\n\n"
                        (repodetails-screenshot--many
                         (concat "(ert-deftest letters/test-greet-%d ()\n"
                                 "  (should (equal (letters-greet \"Ann\")"
                                 " \"Dear Ann,\")))\n\n")
                         1 10)
                        "(provide 'letters-test)\n"))
         (letter-one (concat header greet end))
         (letter-two (concat header drafts end))
         (letter-three (concat header drafts fold end))
         (letter-four (concat header drafts fold missing end))
         (letter-five (concat header drafts drafts-var fold missing end))
         (letter-six (concat header drafts drafts-var fold missing send end))
         (first-files (list (cons "letters.el" letter-one)
                            (cons "LICENSE" repodetails-screenshot--mit)))
         (sent-files (list (cons "letters.el" letter-six)
                           (cons "README.org" readme))))
    (make-directory directory t)
    (repodetails-screenshot--git directory "init" "-q" "--initial-branch=trunk")
    (repodetails-screenshot--change directory josep (- now (* 40 day))
                                    "Write the first letter"
                                    first-files)
    (repodetails-screenshot--change directory josep (- now (* 34 day))
                                    "A draft is a buffer with a recipient"
                                    (list (cons "letters.el" letter-two)))
    (repodetails-screenshot--change directory josep (- now (* 28 day))
                                    "Test what a letter says"
                                    (list (cons "test/letters-test.el" tests)))
    (repodetails-screenshot--change directory josep (- now (* 20 day))
                                    "Fold a long letter at the margin"
                                    (list (cons "letters.el" letter-three)))
    (repodetails-screenshot--change directory josep (- now (* 14 day))
                                    "Say what is missing before sending"
                                    (list (cons "letters.el" letter-four)))
    (repodetails-screenshot--change directory josep (- now (* 8 day))
                                    "Keep the drafts in one place"
                                    (list (cons "letters.el" letter-five)))
    (repodetails-screenshot--change directory josep (- now (* 4 day))
                                    "A letter is sent once"
                                    sent-files)
    (repodetails-screenshot--change directory josep (- now (* 2 day))
                                    "Version 1.4.0"
                                    (list (cons "README.org" readme-final)))
    (repodetails-screenshot--git directory "tag" "v1.4.0")))

(defun repodetails-screenshot--ledger (root now)
  "Write `ledger' under ROOT: Python and Shell, with NOW as the clock."
  (let* ((directory (expand-file-name "ledger/" root))
         (josep (cons "Josep Bigorra" "jjbigorra@gmail.com"))
         (grace (cons "Grace Hopper" "grace@example.org"))
         (day 86400)
         (manifest (concat "[tool.poetry]\nname = \"ledger\"\nversion = \"0.9.0\"\n"
                           "description = \"A plain-text ledger that keeps the books "
                           "of a small workshop\"\n\n"
                           "[tool.poetry.dependencies]\npython = \"^3.11\"\n"
                           "click = \"^8.1\"\nrich = \"^13.7\"\n"))
         (init (concat "\"\"\"A plain-text ledger.\"\"\"\n\n"
                       "from .books import Ledger\n"))
         (totals (concat "    def total_%d(self):\n"
                         "        return sum(entry.amount for entry in"
                         " self.entries) + %d\n\n"))
         (books
          (concat "\"\"\"The books: a list of entries, in the order they were"
                  " written.\"\"\"\n\n"
                  "from dataclasses import dataclass\n\n\n"
                  "@dataclass\nclass Entry:\n"
                  "    day: str\n    name: str\n    amount: float\n\n\n"
                  "class Ledger:\n"
                  "    def __init__(self):\n        self.entries = []\n\n"
                  "    def add(self, entry):\n        self.entries.append(entry)\n\n"
                  (repodetails-screenshot--many totals 1 10)))
         (books-parsed
          (concat "\"\"\"The books: a list of entries, in the order they were"
                  " written.\"\"\"\n\n"
                  "from dataclasses import dataclass\n\n\n"
                  "@dataclass\nclass Entry:\n"
                  "    day: str\n    name: str\n    amount: float\n\n"
                  "    @classmethod\n"
                  "    def parse(cls, line):\n"
                  "        day, name, amount = line.split(None, 2)\n"
                  "        return cls(day, name, float(amount))\n\n\n"
                  "class Ledger:\n"
                  "    def __init__(self):\n        self.entries = []\n\n"
                  "    def add(self, entry):\n        self.entries.append(entry)\n\n"
                  (repodetails-screenshot--many totals 1 10)))
         (accounts
          (concat "\"\"\"What a workshop keeps: the accounts it books to.\"\"\"\n\n"
                  "ACCOUNTS = {\n"
                  "    \"tools\": \"The things the bench needs\",\n"
                  "    \"wood\": \"What the bench turns\",\n"
                  "    \"rent\": \"The roof over the bench\",\n"
                  "}\n\n\n"
                  "def known(name):\n"
                  "    return name in ACCOUNTS\n\n"
                  (repodetails-screenshot--many
                   (concat "def balance_%d(entries):\n"
                           "    return sum(e.amount for e in entries"
                           " if e.name == \"a%d\")\n\n")
                   1 8)))
         (report
          (concat "\"\"\"The report: a table of what the books say.\"\"\"\n\n"
                  "from .books import Ledger\n\n\n"
                  "def table(ledger):\n"
                  "    rows = [(entry.day, entry.name, entry.amount)\n"
                  "            for entry in ledger.entries]\n"
                  "    return rows\n\n"
                  (repodetails-screenshot--many
                   (concat "def column_%d(rows):\n"
                           "    return [row[%d] for row in rows]\n\n")
                   1 8)))
         (install (concat "#!/bin/sh\n"
                          "# Install the ledger into the environment.\n\n"
                          "set -eu\n\n"
                          "prefix=\"${PREFIX:-$HOME/.local}\"\n\n"
                          "# The package is installed from the checkout it runs in.\n"
                          "python3 -m pip install --prefix \"$prefix\" .\n\n"
                          "echo \"ledger is in $prefix/bin\"\n"))
         (release (concat "#!/bin/sh\n"
                          "# Cut a release: the tests, the tag, the notes.\n\n"
                          "set -eu\n\n"
                          "python3 -m pytest -q\n\n"
                          "# The version is the one the manifest names.\n"
                          "version=$(\n"
                          "  python3 - <<'EOF'\n"
                          "  import pathlib, tomllib\n"
                          "  text = pathlib.Path('pyproject.toml').read_text()\n"
                          "  print(tomllib.loads(text)['tool']['poetry']['version'])\n"
                          "EOF\n"
                          ")\n\n"
                          "git tag \"v$version\"\n"
                          "echo \"tagged v$version\"\n"))
         (readme (concat "#+title: ledger\n\n"
                         "A plain-text ledger that keeps the books of a small"
                         " workshop.\n"))
         (readme-final
          (concat readme "\nIt keeps one line an entry, and one file the year.\n\n"
                  "* 0.9.0\n\n- a month is not always thirty days\n"))
         (books-brief
          (concat "\"\"\"The books: a list of entries, in the order they were"
                  " written.\"\"\"\n\n"
                  "from dataclasses import dataclass\n\n\n"
                  "@dataclass\nclass Entry:\n"
                  "    day: str\n    name: str\n    amount: float\n"))
         (books-days
          (concat books-brief "\n\ndef days_in(year, month):\n"
                  "    return calendar.monthrange(year, month)[1]\n"))
         (books-total
          (concat "\"\"\"The books: a list of entries, in the order they were"
                  " written.\"\"\"\n\n"
                  "import calendar\nfrom dataclasses import dataclass\n\n\n"
                  "@dataclass\nclass Entry:\n"
                  "    day: str\n    name: str\n    amount: float\n\n\n"
                  "def days_in(year, month):\n"
                  "    return calendar.monthrange(year, month)[1]\n\n\n"
                  "def total(entries):\n"
                  "    return round(sum(entry.amount for entry in entries), 2)\n"))
         (workshop-files (list (cons "pyproject.toml" manifest)
                               (cons "LICENSE" repodetails-screenshot--gpl)
                               (cons "ledger/__init__.py" init)
                               (cons "ledger/books.py" books)))
         (demo-files (list (cons "README.org" readme)
                           (cons "ledger/books.py" books-brief))))
    (make-directory directory t)
    (repodetails-screenshot--git directory "init" "-q" "--initial-branch=trunk")
    (repodetails-screenshot--change directory josep (- now (* 31 day))
                                    "Keep the books of a workshop"
                                    workshop-files)
    (repodetails-screenshot--change directory josep (- now (* 27 day))
                                    "A line is a date, a name and an amount"
                                    (list (cons "ledger/books.py" books-parsed)))
    (repodetails-screenshot--change directory grace (- now (* 22 day))
                                    "Add the accounts"
                                    (list (cons "ledger/accounts.py" accounts)))
    (repodetails-screenshot--change directory grace (- now (* 18 day))
                                    "Print a balance as a table"
                                    (list (cons "ledger/report.py" report)))
    (repodetails-screenshot--change directory josep (- now (* 15 day))
                                    "Install it where it belongs"
                                    (list (cons "scripts/install.sh" install)))
    (repodetails-screenshot--change directory josep (- now (* 11 day))
                                    "Write the books of the demo workshop"
                                    demo-files)
    (repodetails-screenshot--change directory grace (- now (* 8 day))
                                    "A month is not always thirty days"
                                    (list (cons "ledger/books.py" books-days)))
    (repodetails-screenshot--change directory josep (- now (* 5 day))
                                    "One script to cut a release"
                                    (list (cons "scripts/release.sh" release)))
    (repodetails-screenshot--change directory josep (- now (* 3 day))
                                    "Say what the ledger is"
                                    `(("README.org" . ,readme-final)))
    (repodetails-screenshot--change directory grace (- now (* 1 day))
                                    "Round the cents at the end, not in the middle"
                                    `(("ledger/books.py" . ,books-total)))
    (repodetails-screenshot--git directory "tag" "v0.9.0")))

(defun repodetails-screenshot--demo-repositories (now)
  "Write the three demo repositories, with NOW as the clock."
  (repodetails-screenshot--harbour repodetails-screenshot--demo now)
  (repodetails-screenshot--letters repodetails-screenshot--demo now)
  (repodetails-screenshot--ledger repodetails-screenshot--demo now))

;;;
;;; ====== Drawing the screen ======
;;;

(defun repodetails-screenshot--wait ()
  "Wait until the screen has described every repository."
  (let ((waited 0))
    (while (and (or (process-live-p repodetails--reader)
                    repodetails--queue
                    repodetails--running)
                (< waited 600))
      (accept-process-output nil 0.05)
      (setq waited (1+ waited)))))

(defun repodetails-screenshot--screen ()
  "Return the fleet screen of the demo repositories, as propertized text."
  (let ((repodetails-directories (list repodetails-screenshot--demo))
        (buffer (generate-new-buffer " *repodetails screenshot*")))
    (unwind-protect
      (with-current-buffer buffer
        (repodetails-mode)
        (repodetails--read)
        (repodetails--render)
        (repodetails-screenshot--wait)
        (repodetails--render)
        (buffer-substring (point-min) (point-max)))
      (kill-buffer buffer))))

;;;
;;; ====== Writing the picture ======
;;;

(defun repodetails-screenshot--escape (text)
  "Return TEXT with the characters XML reserves written as entities."
  (replace-regexp-in-string
   "[<>&]"
   (lambda (match)
     (pcase match
            ("<" "&lt;")
            (">" "&gt;")
            (_ "&amp;")))
   text))

(defun repodetails-screenshot--face (face)
  "Return the (:foreground :background :bold) that FACE is drawn with.

FACE is what a character of the buffer carries: a face spec of the package's
own, a face symbol such as `bold' or `shadow', or a list of both.  What is
not said falls back to the colours of the page."
  (let ((foreground nil)
        (background nil)
        (bold nil))
    (dolist (spec (cond ((null face) nil)
                        ((and (consp face) (keywordp (car face))) (list face))
                        ((listp face) face)
                        (t (list face))))
      (cond
        ((and (consp spec) (keywordp (car spec)))
         (setq foreground (or (plist-get spec :foreground) foreground)
               background (or (plist-get spec :background) background)
               bold (or (eq (plist-get spec :weight) 'bold) bold)))
        ((eq spec 'bold) (setq bold t))
        ((eq spec 'shadow) (setq foreground (or foreground "#8a8a8a")))
        ((eq spec 'error) (setq foreground (or foreground "#c0392b")))))
    (list :foreground (or foreground "#1f1f1f")
          :background background
          :bold bold)))

(defun repodetails-screenshot--runs (line)
  "Return the face runs of LINE as (COLUMN WIDTH TEXT FACE)."
  (let ((position 0)
        (length (length line))
        (runs nil))
    (while (< position length)
      (let* ((face (get-text-property position 'face line))
             (end (or (next-single-property-change position 'face line) length)))
        (push (list position (- end position)
                    (substring-no-properties line position end)
                    (repodetails-screenshot--face face))
              runs)
        (setq position end)))
    (nreverse runs)))

(defconst repodetails-screenshot--font-size 14
  "How tall the letters of the picture are, in pixels.")

(defconst repodetails-screenshot--char-width
  (* repodetails-screenshot--font-size 0.6021)
  "How wide a character is, in pixels: the advance of a monospaced letter.")

(defconst repodetails-screenshot--line-height 19
  "How far apart two lines of the picture are, in pixels.")

(defconst repodetails-screenshot--padding 18
  "How much room is left around the text of the picture, in pixels.")

(defconst repodetails-screenshot--title-height 46
  "How much room the window's title bar takes, in pixels.")

(defun repodetails-screenshot--words (content column)
  "Return the words of CONTENT, a run of characters at COLUMN, as pairs.

Each word is a (COLUMN . TEXT) pair, the column being where its first
character sits in the line.  The spaces between them are not words: a
renderer is free to collapse them, and the picture puts every character where
it is by counting columns rather than by asking it to."
  (let ((words nil)
        (index 0)
        (length (length content)))
    (while (< index length)
      (if (eql (aref content index) ?\s)
        (setq index (1+ index))
        (let ((start index))
          (while (and (< index length) (not (eql (aref content index) ?\s)))
            (setq index (1+ index)))
          (push (cons (+ column start) (substring content start index)) words))))
    (nreverse words)))

(defun repodetails-screenshot--positions (column count)
  "Return COUNT x positions, one for each character, from COLUMN on."
  (mapconcat (lambda (index)
               (format "%.1f" (+ repodetails-screenshot--padding
                                 (* (+ column index)
                                    repodetails-screenshot--char-width))))
             (number-sequence 0 (1- count))
             " "))

(defun repodetails-screenshot--rows (lines top)
  "Return the SVG elements that draw LINES, a list of strings, under TOP."
  (let ((parts nil))
    (cl-loop for line in lines
             for row from 0
             do (dolist (run (repodetails-screenshot--runs line))
                  (let* ((column (nth 0 run))
                         (count (nth 1 run))
                         (content (nth 2 run))
                         (face (nth 3 run))
                         (x (+ repodetails-screenshot--padding
                               (* column repodetails-screenshot--char-width)))
                         (y (+ top (* row repodetails-screenshot--line-height)))
                         (width (* count repodetails-screenshot--char-width)))
                    ;; The spaces of the palette bar are the bar itself.
                    (when-let* ((background (plist-get face :background)))
                               (push (format
                                      (concat "<rect x=\"%.1f\" y=\"%.1f\" width=\"%.1f\""
                                              " height=\"%d\" fill=\"%s\"/>")
                                      x (+ y 4) width
                                      (- repodetails-screenshot--line-height 5) background)
                                     parts))
                    (dolist (word (repodetails-screenshot--words content column))
                      (push (format
                             (concat "<text x=\"%s\" y=\"%.1f\" fill=\"%s\"%s>"
                                     "%s</text>")
                             (repodetails-screenshot--positions
                              (car word) (length (cdr word)))
                             (+ y repodetails-screenshot--font-size)
                             (plist-get face :foreground)
                             (if (plist-get face :bold)
                               " font-weight=\"bold\"" "")
                             (repodetails-screenshot--escape (cdr word)))
                            parts)))))
    (nreverse parts)))

(defun repodetails-screenshot--svg (text)
  "Return TEXT, a screen with its faces, drawn as an SVG document."
  (let* ((lines (butlast (split-string text "\n")))
         (columns (apply #'max (mapcar #'length lines)))
         (width (ceiling (+ (* columns repodetails-screenshot--char-width)
                            (* 2 repodetails-screenshot--padding))))
         (height (ceiling (+ repodetails-screenshot--title-height
                             (* (length lines) repodetails-screenshot--line-height)
                             repodetails-screenshot--padding)))
         (rows (repodetails-screenshot--rows lines
                                             repodetails-screenshot--title-height))
         (body (string-join rows "\n")))
    (string-join
     (list
      (format (concat "<svg xmlns=\"http://www.w3.org/2000/svg\""
                      " width=\"%d\" height=\"%d\" viewBox=\"0 0 %d %d\""
                      " font-family=\"DejaVu Sans Mono, Liberation Mono, Menlo,"
                      " Consolas, monospace\" font-size=\"%d\">")
              width height width height repodetails-screenshot--font-size)
      "<defs><clipPath id=\"window\">"
      (format "  <rect x=\"0\" y=\"0\" width=\"%d\" height=\"%d\" rx=\"10\" ry=\"10\"/>"
              width height)
      "</clipPath></defs>"
      "<g clip-path=\"url(#window)\">"
      (format "<rect x=\"0\" y=\"0\" width=\"%d\" height=\"%d\" fill=\"#ffffff\"/>"
              width height)
      (format (concat "<rect x=\"0\" y=\"0\" width=\"%d\" height=\"30\""
                      " fill=\"#f4f4f5\"/>"
                      "<line x1=\"0\" y1=\"30\" x2=\"%d\" y2=\"30\""
                      " stroke=\"#e4e4e7\"/>")
              width width)
      "<circle cx=\"20\" cy=\"15\" r=\"5.5\" fill=\"#ff5f56\"/>"
      "<circle cx=\"38\" cy=\"15\" r=\"5.5\" fill=\"#ffbd2e\"/>"
      "<circle cx=\"56\" cy=\"15\" r=\"5.5\" fill=\"#27c93f\"/>"
      "<text x=\"76\" y=\"20\" fill=\"#6b6b6b\" font-size=\"13\">*repodetails*</text>"
      body
      "</g>"
      (format (concat "<rect x=\"0.5\" y=\"0.5\" width=\"%d\" height=\"%d\" rx=\"10\""
                      " ry=\"10\" fill=\"none\" stroke=\"#d4d4d8\"/>")
              (- width 1) (- height 1))
      "</svg>")
     "\n")))

(defun repodetails-screenshot (&optional output)
  "Draw the demo fleet and write the picture to OUTPUT, `docs/fleet.svg'.

The demo repositories are written into `~/repodetails-demo', which is
removed when the picture is written, and refused when it is already there."
  (when (file-exists-p repodetails-screenshot--demo)
    (user-error "%s is in the way; the script will not empty it"
                repodetails-screenshot--demo))
  (make-directory repodetails-screenshot--demo t)
  (unwind-protect
    (let ((text (progn
                  (repodetails-screenshot--demo-repositories
                   (truncate (float-time)))
                  (repodetails-screenshot--screen)))
          (file (or output (expand-file-name "docs/fleet.svg"
                                             repodetails-screenshot--directory))))
      (repodetails-screenshot--write file (repodetails-screenshot--svg text))
      (message "Wrote %s" (abbreviate-file-name file))
      file)
    (delete-directory repodetails-screenshot--demo t)))

(provide 'repodetails-screenshot)

(repodetails-screenshot)

;;; screenshot.el ends here
