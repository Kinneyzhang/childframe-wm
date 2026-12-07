.DEFAULT_GOAL := check
.NOTPARALLEL:
EMACS ?= emacs
LOAD_PATH = -L . -L lisp -L tests
SOURCES = lisp/childframe-wm-record.el lisp/childframe-wm-tree.el lisp/childframe-wm-theme.el lisp/childframe-wm-present.el lisp/childframe-wm-core.el lisp/childframe-wm-undo.el lisp/childframe-wm-session.el lisp/childframe-wm-commands.el lisp/childframe-wm-title.el lisp/childframe-wm-minibuffer.el lisp/childframe-wm-drag.el lisp/childframe-wm-surface.el lisp/childframe-wm-dock.el childframe-wm.el tests/childframe-wm-tests.el

.PHONY: all compile load test acceptance check clean structure-check api-check setup-hooks

all: check

compile:
	rm -f *.elc lisp/*.elc tests/*.elc
	$(EMACS) -Q --batch $(LOAD_PATH) \
		--eval '(setq load-prefer-newer t byte-compile-error-on-warn t)' \
		--eval '(require (quote cl-lib))' \
		--eval '(unless (cl-every (function byte-compile-file) (quote ($(foreach file,$(SOURCES),"$(file)")))) (kill-emacs 1))'

load: compile
	$(EMACS) -Q --batch $(LOAD_PATH) --eval '(require (quote childframe-wm))' \
		--eval '(princ "childframe-wm load OK\n")'

acceptance:
	python3 scripts/run-acceptance.py --emacs "$(EMACS)"

test: acceptance

structure-check:
	python3 scripts/check-repository.py

setup-hooks:
	git config --local core.hooksPath .githooks

api-check:
	$(EMACS) -Q --batch $(LOAD_PATH) --eval '(setq load-prefer-newer t)' -l scripts/check-api.el

check: structure-check compile acceptance api-check

clean:
	rm -f *.elc lisp/*.elc tests/*.elc
