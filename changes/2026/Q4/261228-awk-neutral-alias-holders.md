---
source_format: verbatim
---
# Package alias holders independent of the awk implementation

## Requirements

1. WHEN several packages declare the same alias THE SYSTEM SHALL list exactly those packages, separated by `, `, under every awk the engine supports, mawk included.
   - Source: owner's request, item 1.
2. THE engine and the CLI SHALL hold no other assignment that tests membership of the array it writes in the same expression.
   - Source: owner's request, item 2.
3. WHEN the repository's gates run on a host where mawk is installed but is not the `awk` on `PATH`, as on CI's Ubuntu runners, THE SYSTEM SHALL run the engine's unit suite once more with mawk as `awk`.
   - Source: owner's request, item 3.
4. `bash cli/tests/verify.sh all` SHALL pass.
   - Source: owner's request, item 4.

## Requirements coverage

| Requirement | Delivered by |
|---|---|
| 1 | step 1 |
| 2 | step 1 |
| 3 | step 2 |
| 4 | step 3 |

## Approach

mawk creates `pkr_holders[v]` for the left side of `pkr_holders[v] = (v in pkr_holders) ? ... : ...` before it evaluates the right side, so the first holder is appended to an empty string; gawk evaluates the right side first. Testing membership in an `if` before either assignment gives one answer under both. The existing case in `cli/tests/unit-engine.sh`, `read_source_entries states`, already fails under mawk without the fix, so it is the regression test.

CI selects gawk on Ubuntu while Ubuntu itself installs mawk as `awk`. The gate runner, which owns the gate list, reruns `unit-engine` with a link named `awk` to mawk first on `PATH` when mawk is present and is not already the `awk` on `PATH`; where mawk is absent the rerun is listed as skipped. No workflow file changes.

## Work steps

- [x] 1. Test membership before assigning the alias holders, in `engine/lib/common.sh` - check: a search of `engine/` and `cli/` for `x[k] = (k in x) ...` finds no other assignment into the array it tests; `bash cli/tests/unit-engine.sh` passes under mawk, and fails on `read_source_entries states` with the old line.
- [x] 2. Rerun the engine's unit suite under mawk in the gate runner, in `cli/tests/verify.sh` - check: with mawk as `awk` the rerun is not started; with a stand-in `awk` reporting GNU Awk first on `PATH` it is; under mawk the rerun fails without step 1.
- [x] 3. Open the next patch version and record the fix, in `CHANGELOG.md`, `engine/VERSION`, `examples/*/intelligence.yaml` and `examples/*/intelligence.lock` - check: `bash cli/tests/verify.sh all` passes.

## Open questions

## Source as captured

Что видно: `bash cli/tests/verify.sh tests` на этой машине не проходит, падает unit-engine, проверка "read_source_entries states":
  ожидается  twin:rules|ambiguous||twin|@a/one, @b/two
  получается twin:rules|ambiguous||twin|, @a/one, @b/two
То есть в сообщении о псевдониме, который объявили несколько пакетов, появляется лишняя запятая в начале.

Причина: engine/lib/common.sh, строка 3776 (коммит b01ae35):
  pkr_holders[v] = (v in pkr_holders) ? pkr_holders[v] ", " pkr_cur : pkr_cur
mawk создаёт элемент pkr_holders[v] ещё до вычисления правой части, поэтому `v in pkr_holders` сразу истинно. gawk вычисляет правую часть раньше, и ошибки не видно.

Что нужно:
1. Исправить причину так, чтобы результат не зависел от реализации awk. Не решать это установкой gawk и не менять ожидание теста.
2. Поискать в engine/ и cli/ другие присваивания вида `x[k] = (k in x) ? ...` и исправить их так же.
3. Сделать так, чтобы эта ошибка ловилась и в CI: сейчас CI на ubuntu зелёный. Предложи самый простой способ прогонять unit-engine под mawk.
4. Прогнать `bash cli/tests/verify.sh all`.
