#!/usr/bin/env bash
#
# git-undo — безопасный откат типовых ошибок в git.
# https://github.com/Golopmoui3/git-undo

set -euo pipefail

VERSION="1.0"

# ---------- цветной вывод (только в терминале) ----------
if [[ -t 1 ]]; then
    C_OK=$'\033[1;32m'; C_WARN=$'\033[1;33m'; C_ERR=$'\033[1;31m'
    C_DIM=$'\033[2m'; C_OFF=$'\033[0m'
else
    C_OK=""; C_WARN=""; C_ERR=""; C_DIM=""; C_OFF=""
fi

info() { printf '%s==>%s %s\n' "$C_OK" "$C_OFF" "$*"; }
ok()   { printf '%s  ok%s %s\n' "$C_OK" "$C_OFF" "$*"; }
warn() { printf '%s  !!%s %s\n' "$C_WARN" "$C_OFF" "$*" >&2; }
die() {
    printf '%sошибка:%s %s\n' "$C_ERR" "$C_OFF" "$1" >&2
    if [[ $# -gt 1 ]]; then printf '\n%s\n' "$2" >&2
    else printf '\nЗапустите с --help для справки.\n' >&2; fi
    exit 1
}

usage() {
    cat <<'EOF'
git-undo 1.0 — безопасный откат типовых ошибок в git (dry-run по умолчанию)

Использование:
  git-undo.sh <режим> [--apply] [файлы...]

Режимы (ровно один на запуск):
  --commit             откатить ПОСЛЕДНИЙ коммит; изменения останутся
                       в индексе (git reset --soft HEAD~1)
  --commit-discard     откатить последний коммит и ВЫБРОСИТЬ его изменения
                       вместе с несохранёнными (git reset --hard HEAD~1)
  --unstage ФАЙЛ...    убрать файл(ы) из индекса — файлы остаются на диске
                       (git restore --staged)
  --discard ФАЙЛ...    вернуть файл(ы) к состоянию последнего коммита,
                       выбросив ВСЕ правки, включая застейдженные
                       (git restore --source=HEAD --staged --worktree)

Параметры:
  --apply              выполнить (без него — dry-run: только показать план)
  -h, --help           показать эту справку и выйти
  -V, --version        показать версию и выйти

Примеры:
  git-undo.sh --commit                       # показать план отката коммита
  git-undo.sh --commit --apply               # откатить коммит, изменения в индексе
  git-undo.sh --commit-discard --apply       # откатить коммит и потерять изменения
  git-undo.sh --unstage file1.txt file2.txt --apply
  git-undo.sh --discard src/app.py --apply

После отката коммита вернуть его можно командой:
  git reset --soft ORIG_HEAD
EOF
}

# ---------- разбор аргументов ----------
mode=""
apply=0
files=()

while [[ $# -gt 0 ]]; do
    case "$1" in
        -h|--help)    usage; exit 0 ;;
        -V|--version) printf 'git-undo %s\n' "$VERSION"; exit 0 ;;
        --commit|--commit-discard|--unstage|--discard)
            if [[ -n "$mode" && "$mode" != "$1" ]]; then
                die "указаны два режима: «$mode» и «$1»." \
                    "Один запуск — один режим. Для нескольких операций запустите скрипт несколько раз."
            fi
            mode="$1"; shift ;;
        --apply) apply=1; shift ;;
        --) shift
            while [[ $# -gt 0 ]]; do files+=("$1"); shift; done ;;
        -*) die "неизвестный параметр: $1 (см. --help)" ;;
        *)  files+=("$1"); shift ;;
    esac
done

[[ -n "$mode" ]] || die "не указан режим." \
    "Режимы: --commit, --commit-discard, --unstage ФАЙЛ..., --discard ФАЙЛ...
Пример: git-undo.sh --commit --apply"

case "$mode" in
    --commit|--commit-discard)
        [[ ${#files[@]} -eq 0 ]] || die "режим $mode не принимает файлов (получено: ${files[*]})"
        ;;
    *)
        [[ ${#files[@]} -gt 0 ]] || die "режиму $mode нужен хотя бы один файл." \
            "Пример: git-undo.sh $mode файл.txt --apply"
        ;;
esac

# ---------- проверка репозитория ----------
[[ "$(git rev-parse --is-inside-work-tree 2>/dev/null)" == "true" ]] \
    || die "текущая папка — не рабочий git-репозиторий"

tracked() { git ls-files --error-unmatch -- "$1" >/dev/null 2>&1; }

print_dry_plan() {
    info "DRY-RUN — ничего не делается. План:"
    printf '   %s\n' "$@"
    printf '   %s(для выполнения добавьте --apply)%s\n' "$C_DIM" "$C_OFF"
}

# ---------- откат последнего коммита ----------
if [[ "$mode" == "--commit" || "$mode" == "--commit-discard" ]]; then
    if ! git rev-parse --verify --quiet HEAD >/dev/null; then
        die "в репозитории нет коммитов — откатывать нечего."
    fi
    if ! git rev-parse --verify --quiet HEAD~1 >/dev/null; then
        die "HEAD — это первый коммит репозитория, откатить его через HEAD~1 нельзя." \
            "Если очень нужно: git update-ref -d HEAD (коммит исчезнет, файлы останутся)."
    fi
    last_commit="$(git log -1 --format='%h %s')"

    if [[ "$mode" == "--commit" ]]; then
        if [[ "$apply" -eq 1 ]]; then
            info "Откатываю последний коммит"
            git reset --soft HEAD~1
            ok "Коммит «$last_commit» откачен, его изменения остались в индексе."
        else
            print_dry_plan \
                "git reset --soft HEAD~1  # коммит «$last_commit» исчезнет из истории," \
                "                         # его изменения останутся в индексе (staged)"
        fi
    else
        if [[ "$apply" -eq 1 ]]; then
            warn "Разрушительная операция: изменения будут потеряны безвозвратно"
            git reset --hard HEAD~1
            ok "Коммит «$last_commit» откачен вместе с изменениями."
        else
            plan=( "git reset --hard HEAD~1  # коммит «$last_commit» исчезнет из истории," \
                   "                         # его изменения будут потеряны безвозвратно" )
            dirty="$(git status --porcelain --untracked-files=no | wc -l | tr -d ' ')"
            if [[ "$dirty" -gt 0 ]]; then
                plan+=( "                         # внимание: ещё $dirty несохраненных правок пропадут тоже" )
            fi
            print_dry_plan "${plan[@]}"
        fi
    fi
    printf '  %sВернуть коммит обратно: git reset --soft ORIG_HEAD%s\n' "$C_DIM" "$C_OFF"
    exit 0
fi

# ---------- режимы с файлами ----------
failed=0
plan_cmds=()
for f in "${files[@]}"; do
    if [[ "$mode" == "--unstage" ]]; then
        if ! tracked "$f"; then
            warn "«$f»: не в индексе — unstage не нужен (untracked?)"
            failed=$((failed + 1))
            continue
        fi
        plan_cmds+=("git restore --staged -- \"$f\"")
    else # --discard
        if ! tracked "$f"; then
            if [[ ! -e "$f" ]]; then
                warn "«$f»: не найден и не отслеживается — делать нечего"
            else
                warn "«$f»: не отслеживается git — restore его не трогает; удалите вручную"
            fi
            failed=$((failed + 1))
            continue
        fi
        if git cat-file -e "HEAD:$f" 2>/dev/null; then
            plan_cmds+=("git restore --source=HEAD --staged --worktree -- \"$f\"  # правки будут потеряны")
        else
            plan_cmds+=("git restore --staged -- \"$f\"  # новый файл (нет в HEAD) — убираем из индекса")
        fi
    fi
done

if [[ ${#plan_cmds[@]} -eq 0 ]]; then
    die "нет ни одного файла, пригодного для операции (см. предупреждения выше)"
fi

if [[ "$apply" -eq 1 ]]; then
    info "Выполняю:"
    for f in "${files[@]}"; do
        if [[ "$mode" == "--unstage" ]]; then
            tracked "$f" || continue
            git restore --staged -- "$f"
            ok "«$f» убран из индекса (файл на диске не тронут)"
        else
            tracked "$f" || continue
            if git cat-file -e "HEAD:$f" 2>/dev/null; then
                warn "«$f»: правки с момента HEAD будут потеряны"
                git restore --source=HEAD --staged --worktree -- "$f"
                ok "«$f» возвращён к состоянию HEAD"
            else
                git restore --staged -- "$f"
                ok "«$f» убран из индекса (файла нет в HEAD; при необходимости удалите вручную)"
            fi
        fi
    done
else
    print_dry_plan "${plan_cmds[@]}"
fi

[[ "$failed" -eq 0 ]] || exit 1
exit 0
