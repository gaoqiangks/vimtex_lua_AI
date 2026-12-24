MYVIM ?= nvim --clean --headless

.PHONY: test benchmark benchmark-workloads

test:
	@INMAKE=1 $(MYVIM) -u test.lua
	@$(MYVIM) -l completion.lua

benchmark:
	@$(MYVIM) -l benchmark.lua

benchmark-workloads:
	@for workload in toc indent prose verbatim fold bib editing quickfix; do \
		$(MYVIM) -l workloads.lua $$workload || exit 1; \
	done
