ifeq ($(origin CC), default)
  CC := clang
endif
# Release CFLAGS tuned for end-to-end stage0+stage1 wallclock (the C VM
# is built once per --c-vm bootstrap and used to compile compiler/tungsten.w
# once). Re-benchmarked 2026-07-03 on the slab-AST workload (stage 1
# ~13s VM time; the old 4.3s-era table that picked -Os is obsolete):
#
#   -O2 no-LTO:      stage1-VM 12.0s   (winner)
#   -O3 no-LTO:      stage1-VM 12.1s
#   -Os no-LTO:      stage1-VM 13.1s   (prior winner, now ~8% slower)
#
# Emitted stage-1 .ll verified byte-identical across all three. The
# slab-AST dispatch path benefits from -O2's extra inlining more than
# the old hash-node workload did; i-cache pressure no longer dominates.
# LTO across translation units adds 200-400ms of compile time without
# speeding up the dispatch loop meaningfully — the dispatch is already
# in one TU. -DNDEBUG strips assert(); -march=native lets clang use the
# host's full instruction set for the bit-twiddling hot ops (kind tag
# tests, NaN-box decode).
# Host-ISA gate: -march=native exposed an operand-stack OOB in the x86 Linux
# bytecode-dispatch path. A pop to sp == 0 refreshed the TOS cache from
# vm.stack[sp - 1], aliasing the adjacent `ip` field and intermittently
# derailing stage-1 self-compilation. NEXT now skips that reload on an empty
# stack, but retain the portable Linux baseline until the sanitizer build and
# full stage-1 identity path have also passed on x86_64. macOS/arm64 — validated
# with the sanitizer and release builds — keeps -march=native.
UNAME_S := $(shell uname -s)
ifeq ($(UNAME_S),Darwin)
  ARCH_FLAGS ?= -march=native -mtune=native
else
  ARCH_FLAGS ?= -mtune=generic
endif
# No -g: this binary is a throwaway stage0 host. Debug info bloated the image
# and did not pay for itself on the stage1 wallclock (measured 2026-07-10).
CFLAGS ?= -O2 $(ARCH_FLAGS) -DNDEBUG -std=c11 -Wall -Wextra -Wpedantic
# -D_DEFAULT_SOURCE: with strict -std=c11, glibc hides every POSIX prototype
# (strdup, realpath, popen, …); implicit declarations truncate returned
# pointers to int on x86_64 and the VM segfaults at startup on Linux.
# Darwin ignores the macro.
CPPFLAGS ?= -Iinclude -I../../runtime -D_DEFAULT_SOURCE
BUILD_DIR ?= build
BIN := $(BUILD_DIR)/tungsten-c
SRC := $(wildcard src/*.c)
OBJ := $(SRC:src/%.c=$(BUILD_DIR)/%.o)
DEP := $(OBJ:.o=.d)

.PHONY: all bootstrap-lex bootstrap-parse bootstrap-tokens bootstrap-ast clean test

all: $(BIN)

$(BUILD_DIR):
	mkdir -p $(BUILD_DIR)

$(BUILD_DIR)/%.o: src/%.c include/tc.h | $(BUILD_DIR)
	$(CC) $(CPPFLAGS) $(CFLAGS) -MMD -MP -c $< -o $@

$(BUILD_DIR)/lexer.o: include/unit_mixed_case_names.inc

# vm_call_body.inc is included twice by vm.c for the cached/non-cached call
# paths. The generic object rule cannot discover that dependency until vm.c is
# compiled, and older .d files did not list it, so an edited dispatch body
# could otherwise leave a stale stage-0 VM even under `tungsten build --force`.
$(BUILD_DIR)/vm.o: src/vm_call_body.inc src/w_lexchar_cache.inc

$(BIN): $(OBJ)
	$(CC) $(CFLAGS) $(OBJ) -o $@

-include $(DEP)

test: $(BIN)
	TUNGSTEN_LEX64_TABLE=../../languages/tungsten/tungsten.lex64 $(BIN) ../../spec/compiler/bootstrap_cpu_spec.w
	@for spelling in camelCase _camelCase @camelCase @@camelCase '$$camelCase'; do \
		output="$$(TUNGSTEN_LEX64_TABLE=../../languages/tungsten/tungsten.lex64 $(BIN) --syntax-tokens-only -e "$$spelling = 1" 2>&1)"; rc=$$?; \
		if [ "$$rc" -eq 0 ]; then echo "$$spelling unexpectedly lexed" >&2; exit 1; fi; \
		printf '%s\n' "$$output" | grep -F "uppercase ASCII is not valid in identifiers: '$$spelling'" >/dev/null || exit 1; \
	done
	@TUNGSTEN_LEX64_TABLE=../../languages/tungsten/tungsten.lex64 $(BIN) --syntax-tokens-only -e 'eV mmHg kWh' >/dev/null
	@if TUNGSTEN_LEX64_TABLE=../../languages/tungsten/tungsten.lex64 \
		$(BIN) --check-ast ../../compiler/test/fixtures/frontend_fuzz_62f1c679cc3ef149.w >/dev/null 2>&1; then \
		echo "orphan top-level indentation unexpectedly parsed" >&2; \
		exit 1; \
	fi
	TUNGSTEN_LEX64_TABLE=../../languages/tungsten/tungsten.lex64 $(BIN) tests/smoke.w
	@TUNGSTEN_LEX64_TABLE=../../languages/tungsten/tungsten.lex64 $(BIN) tests/exit_status.w; \
		status=$$?; \
		if [ "$$status" -ne 37 ]; then \
			echo "exit status regression: expected 37, got $$status" >&2; \
			exit 1; \
		fi
	TUNGSTEN_LEX64_TABLE=../../languages/tungsten/tungsten.lex64 $(BIN) tests/hash_delete.w | \
		diff -u tests/hash_delete.expected -
	TUNGSTEN_LEX64_TABLE=../../languages/tungsten/tungsten.lex64 $(BIN) tests/array_unshift.w | \
		diff -u tests/array_unshift.expected -
	TUNGSTEN_LEX64_TABLE=../../languages/tungsten/tungsten.lex64 $(BIN) tests/go_identifier.w | \
		diff -u tests/go_identifier.expected -
	TUNGSTEN_LEX64_TABLE=../../languages/tungsten/tungsten.lex64 $(BIN) tests/contextual_keywords.w | \
		diff -u tests/contextual_keywords.expected -
	TUNGSTEN_LEX64_TABLE=../../languages/tungsten/tungsten.lex64 $(BIN) tests/multi_assign.w | \
		diff -u tests/multi_assign.expected -
	TUNGSTEN_LEX64_TABLE=../../languages/tungsten/tungsten.lex64 $(BIN) tests/and_or_values.w | \
		diff -u tests/and_or_values.expected -
	@for src in 'go -> 1' 'x = go -> 1' 'go	-> 1' 'fn f(x)' '@gpu fn k(a)'; do \
		TUNGSTEN_LEX64_TABLE=../../languages/tungsten/tungsten.lex64 $(BIN) --syntax-tokens-only -e "$$src" | \
			grep -E '^ +[0-9]+ KEYWORD +.*text="(go|fn|on)"' >/dev/null || { echo "keyword form not lexed as KEYWORD: $$src" >&2; exit 1; }; \
	done
	@for src in 'go = 1' 'x.go -> 1' 'x&.go' '{go: 1}' '-> go(x)' 'fn = 1' 'x.fn y' '-> f(fn)' \
		'on = 1' '-> pause(on)' 'x.on' 'on macos'; do \
		TUNGSTEN_LEX64_TABLE=../../languages/tungsten/tungsten.lex64 $(BIN) --syntax-tokens-only -e "$$src" | \
			grep -E '^ +[0-9]+ ID +.*text="(go|fn|on)"' >/dev/null || { echo "word not lexed as ID: $$src" >&2; exit 1; }; \
	done
	TUNGSTEN_LEX64_TABLE=../../languages/tungsten/tungsten.lex64 $(BIN) tests/positional_arity.w | \
		diff -u tests/positional_arity.expected -
	TUNGSTEN_LEX64_TABLE=../../languages/tungsten/tungsten.lex64 $(BIN) tests/string_buffer_size.w | \
		diff -u tests/string_buffer_size.expected -
	TUNGSTEN_LEX64_TABLE=../../languages/tungsten/tungsten.lex64 $(BIN) tests/string_search_offset.w | \
		diff -u tests/string_search_offset.expected -
	TUNGSTEN_LEX64_TABLE=../../languages/tungsten/tungsten.lex64 $(BIN) tests/file_stat_manifest.w | \
		diff -u tests/file_stat_manifest.expected -
	TUNGSTEN_LEX64_TABLE=../../languages/tungsten/tungsten.lex64 $(BIN) tests/implicit_constructor.w | \
		diff -u tests/implicit_constructor.expected -
	TUNGSTEN_LEX64_TABLE=../../languages/tungsten/tungsten.lex64 $(BIN) tests/inherited_dispatch.w | \
		diff -u tests/inherited_dispatch.expected -
	TUNGSTEN_LEX64_TABLE=../../languages/tungsten/tungsten.lex64 $(BIN) tests/class_reopening.w | \
		diff -u tests/class_reopening.expected -
	TUNGSTEN_LEX64_TABLE=../../languages/tungsten/tungsten.lex64 $(BIN) tests/trait_dispatch.w | \
		diff -u tests/trait_dispatch.expected -
	TUNGSTEN_LEX64_TABLE=../../languages/tungsten/tungsten.lex64 $(BIN) tests/literal_print.w | \
		diff -u tests/literal_print.expected -
	TUNGSTEN_LEX64_TABLE=../../languages/tungsten/tungsten.lex64 $(BIN) tests/bit_count_intrinsics.w | \
		diff -u tests/bit_count_intrinsics.expected -
	TUNGSTEN_LEX64_TABLE=../../languages/tungsten/tungsten.lex64 $(BIN) tests/compound_assignment_ops.w | \
		diff -u tests/compound_assignment_ops.expected -
	TUNGSTEN_LEX64_TABLE=../../languages/tungsten/tungsten.lex64 $(BIN) --dump-ast tests/postfix_rescue_assign.w | \
		diff -u tests/postfix_rescue_assign.expected -
	TUNGSTEN_LEX64_TABLE=../../languages/tungsten/tungsten.lex64 $(BIN) tests/operand_stack_empty_transition.w | \
		diff -u tests/operand_stack_empty_transition.expected -
	TUNGSTEN_LEX64_TABLE=../../languages/tungsten/tungsten.lex64 $(BIN) tests/ascii_string.w | \
		diff -u tests/ascii_string.expected -
	TUNGSTEN_LEX64_TABLE=../../languages/tungsten/tungsten.lex64 $(BIN) tests/quote_marks.w | \
		diff -u tests/quote_marks.expected -
	@if TUNGSTEN_LEX64_TABLE=../../languages/tungsten/tungsten.lex64 \
		$(BIN) --check-lex tests/ascii_string_non_ascii.w >/dev/null 2>&1; then \
		echo "non-ASCII single quote unexpectedly accepted" >&2; exit 1; \
	fi
	@if TUNGSTEN_LEX64_TABLE=../../languages/tungsten/tungsten.lex64 \
		$(BIN) --check-lex tests/ascii_string_unterminated.w >/dev/null 2>&1; then \
		echo "unterminated single quote unexpectedly accepted" >&2; exit 1; \
	fi
	TUNGSTEN_LEX64_TABLE=../../languages/tungsten/tungsten.lex64 $(BIN) --check-ast tests/parenthesized_type_hint.w
	TUNGSTEN_LEX64_TABLE=../../languages/tungsten/tungsten.lex64 $(BIN) --dump-ast tests/parenthesized_type_hint.w | \
		diff -u tests/parenthesized_type_hint.expected -
	TUNGSTEN_LEX64_TABLE=../../languages/tungsten/tungsten.lex64 $(BIN) tests/parenthesized_type_hint.w | \
		diff -u tests/parenthesized_type_hint.output -
	TUNGSTEN_LEX64_TABLE=../../languages/tungsten/tungsten.lex64 $(BIN) --check-ast tests/operator_method_name.w
	TUNGSTEN_LEX64_TABLE=../../languages/tungsten/tungsten.lex64 $(BIN) --check-ast tests/uppercase_method_suffix.w
	TUNGSTEN_LEX64_TABLE=../../languages/tungsten/tungsten.lex64 $(BIN) tests/uppercase_method_suffix.w
	TUNGSTEN_LEX64_TABLE=../../languages/tungsten/tungsten.lex64 $(BIN) tests/embedded_ll_vector_const.w | \
		diff -u tests/embedded_ll_vector_const.expected -
	TUNGSTEN_LEX64_TABLE=../../languages/tungsten/tungsten.lex64 $(BIN) tests/embedded_asm_hash_immediate.w | \
		diff -u tests/embedded_asm_hash_immediate.expected -
	@test "$$(TUNGSTEN_LEX64_TABLE=../../languages/tungsten/tungsten.lex64 \
		$(BIN) --dump-ast tests/embedded_asm_hash_immediate.w | grep -o ':node => :method_def' | wc -l | tr -d ' ')" = 2
	TUNGSTEN_LEX64_TABLE=../../languages/tungsten/tungsten.lex64 $(BIN) tests/wvalue_literal.w | \
		diff -u tests/wvalue_literal.expected -
	TUNGSTEN_LEX64_TABLE=../../languages/tungsten/tungsten.lex64 $(BIN) tests/heredoc_literal_expression.w | \
		diff -u tests/heredoc_literal_expression.expected -
	TUNGSTEN_LEX64_TABLE=../../languages/tungsten/tungsten.lex64 $(BIN) tests/wire_fixed_records.w | \
		diff -u tests/wire_fixed_records.expected -
	TUNGSTEN_LEX64_TABLE=../../languages/tungsten/tungsten.lex64 $(BIN) tests/content_temp_map.w | \
		diff -u tests/content_temp_map.expected -
	TUNGSTEN_LEX64_TABLE=../../languages/tungsten/tungsten.lex64 $(BIN) tests/keyword_hash_argument.w | \
		diff -u tests/keyword_hash_argument.expected -
	TUNGSTEN_LEX64_TABLE=../../languages/tungsten/tungsten.lex64 $(BIN) tests/string_radix_conversion.w | \
		diff -u tests/string_radix_conversion.expected -
	@test "$$(TUNGSTEN_LEX64_TABLE=../../languages/tungsten/tungsten.lex64 \
		$(BIN) --dump-ast tests/embedded_ll_vector_const.w | grep -o ':node => :fn_def' | wc -l | tr -d ' ')" = 1
	@test "$$(TUNGSTEN_LEX64_TABLE=../../languages/tungsten/tungsten.lex64 \
		$(BIN) --dump-ast tests/embedded_ll_vector_const.w | grep -o ':node => :method_def' | wc -l | tr -d ' ')" = 2
	@test "$$(TUNGSTEN_LEX64_TABLE=../../languages/tungsten/tungsten.lex64 \
		$(BIN) --dump-ast tests/embedded_ll_vector_const.w | grep -o ':from_fn => true' | wc -l | tr -d ' ')" = 2
	@test "$$(TUNGSTEN_LEX64_TABLE=../../languages/tungsten/tungsten.lex64 \
		$(BIN) --dump-ast tests/yield_ast.w | grep -o ':node => :yield' | wc -l | tr -d ' ')" = 3
	TUNGSTEN_LEX64_TABLE=../../languages/tungsten/tungsten.lex64 $(BIN) tests/yield_ast.w
	cd ../.. && TUNGSTEN_LEX64_TABLE=languages/tungsten/tungsten.lex64 \
		implementations/c/build/tungsten-c implementations/c/tests/project_relative_use.w
	bash ../../scripts/test-bootstrap-stage1-artifact.sh

bootstrap-lex: $(BIN)
	@for f in ../../compiler/tungsten.w ../../compiler/lib/*.w; do \
		printf '%s: ' "$$f"; \
		TUNGSTEN_LEX64_TABLE=../../languages/tungsten/tungsten.lex64 $(BIN) --check-lex "$$f" || exit 1; \
	done

bootstrap-tokens: $(BIN)
	@for f in ../../compiler/tungsten.w ../../compiler/lib/*.w; do \
		printf '%s: ' "$$f"; \
		TUNGSTEN_LEX64_TABLE=../../languages/tungsten/tungsten.lex64 $(BIN) --check-syntax-tokens "$$f" || exit 1; \
	done

bootstrap-parse: $(BIN)
	@for f in ../../compiler/tungsten.w ../../compiler/lib/*.w; do \
		printf '%s: ' "$$f"; \
		TUNGSTEN_LEX64_TABLE=../../languages/tungsten/tungsten.lex64 $(BIN) --check-parse "$$f" || exit 1; \
	done

bootstrap-ast: $(BIN)
	@for f in ../../compiler/tungsten.w ../../compiler/lib/*.w; do \
		printf '%s: ' "$$f"; \
		TUNGSTEN_LEX64_TABLE=../../languages/tungsten/tungsten.lex64 $(BIN) --check-ast "$$f" || exit 1; \
	done

clean:
	rm -rf $(BUILD_DIR)
