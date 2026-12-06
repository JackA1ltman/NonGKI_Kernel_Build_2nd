#!/usr/bin/env bash
# Patches author: Sakion-Team @ GitHub
#                 AlexLiuDev233 @ GitHub
# Shell author: JackA1ltman <cs2dtzq@163.com>
# Tested kernel versions: 5.4, 4.19, 4.14, 4.9, 4.4, 3.18
# Re:Kernel version: 11.7 (NonGKI 3.18-5.4 compatible, Cgroup v1 & v2)
# 20261206

set -euo pipefail

patch_files=(
    drivers/net/Kconfig
    drivers/net/Makefile
    drivers/android/binder.c
    drivers/android/binder_alloc.c
    kernel/signal.c
)

if [ -f Makefile ]; then
    KERNEL_VERSION=$(head -n 3 Makefile | grep -E 'VERSION|PATCHLEVEL' | awk '{print $3}' | paste -sd '.')
    FIRST_VERSION=$(echo "$KERNEL_VERSION" | awk -F '.' '{print $1}')
    SECOND_VERSION=$(echo "$KERNEL_VERSION" | awk -F '.' '{print $2}')
fi

for i in "${patch_files[@]}"; do

    if [ ! -f "$i" ]; then
        if [ "$i" = "drivers/android/binder_alloc.c" ]; then
            echo "Info: $i not present (3.18/4.4 binder handled in drivers/android/binder.c)"
            continue
        fi
        echo "Error: $i not found" >&2
        exit 1
    fi

    if grep -q "rekernel" "$i"; then
        echo "Warning: $i contains Re:Kernel"
        continue
    fi

    case $i in
    # drivers/ changes
    ## net/Kconfig
    drivers/net/Kconfig)
        awk '
        { lines[NR] = $0; if ($0 ~ /^endif([[:space:]]|$)/) last_endif = NR }
        END {
            if (!last_endif) exit 2
            for (k = 1; k <= NR; k++) {
                if (k == last_endif) {
                    print ""
                    print "source \"drivers/net/rekernel/Kconfig\""
                    print ""
                }
                print lines[k]
            }
        }' "$i" > "${i}.tmp" && mv "${i}.tmp" "$i"
        grep -q 'source "drivers/net/rekernel/Kconfig"' "$i" || { echo "Error: Failed to patch $i" >&2; exit 1; }
        ;;

    ## net/Makefile
    drivers/net/Makefile)
        printf '\nobj-$(CONFIG_REKERNEL) += rekernel/\n' >> "$i"
        grep -q 'obj-\$(CONFIG_REKERNEL) += rekernel/' "$i" || { echo "Error: Failed to patch $i" >&2; exit 1; }
        ;;

    ## android/binder.c
    drivers/android/binder.c)
        if grep -q '#include "binder_trace.h"' "$i"; then
            inc_anchor='#include "binder_trace.h"'
        elif grep -q '#include <linux/spinlock.h>' "$i"; then
            inc_anchor='#include <linux/spinlock.h>'
        else
            echo "Error: Could not find include anchor in $i" >&2
            exit 1
        fi

        awk -v anchor="$inc_anchor" '
        {
            print
            if (!done && index($0, anchor) > 0) {
                print "#ifdef CONFIG_REKERNEL"
                print "#include <net/rekernel.h>"
                print "#endif /* CONFIG_REKERNEL */"
                done = 1
            }
        }
        END { if (!done) exit 2 }
        ' "$i" > "${i}.tmp" && mv "${i}.tmp" "$i"

        awk '
        {
            if (!done && $0 ~ /trace_binder_transaction\(reply,[[:space:]]*t,[[:space:]]*target_node\);/) {
                print "#ifdef CONFIG_REKERNEL"
                print "\tif (target_proc)"
                print "\t\trekernel_binder_transaction(reply, proc->pid, proc->tsk,"
                print "\t\t\t\t\t    target_proc->pid, target_proc->tsk, tr);"
                print "#endif /* CONFIG_REKERNEL */"
                done = 1
            }
            print
        }
        END { if (!done) exit 2 }
        ' "$i" > "${i}.tmp" && mv "${i}.tmp" "$i"

        if [ ! -f "drivers/android/binder_alloc.c" ]; then
            awk '
            { lines[NR] = $0 }
            END {
                target = 0
                for (k = 1; k <= NR; k++) {
                    if (lines[k] ~ /proc->free_async_space[[:space:]]*</) {
                        if (lines[k] ~ /if[[:space:]]*\([[:space:]]*is_async/) {
                            target = k
                            break
                        } else if (k > 1 && lines[k-1] ~ /if[[:space:]]*\([[:space:]]*is_async/) {
                            target = k - 1
                            break
                        }
                    }
                }
                if (!target) exit 2
                for (k = 1; k <= NR; k++) {
                    if (k == target) {
                        print "#ifdef CONFIG_REKERNEL"
                        print "\trekernel_binder_alloc_buf(proc->pid, proc->free_async_space,"
                        print "\t\t\t\t  size + sizeof(struct binder_buffer), is_async);"
                        print "#endif /* CONFIG_REKERNEL */"
                    }
                    print lines[k]
                }
            }
            ' "$i" > "${i}.tmp" && mv "${i}.tmp" "$i"
        fi

        if grep -q 'binder_find_outdated_transaction_ilocked' "$i"; then
            if grep -q 'if ((t->flags & TF_UPDATE_TXN) && proc->is_frozen) {' "$i"; then
                awk '
                {
                    if (!done && $0 ~ /if \(\(t->flags & TF_UPDATE_TXN\) && proc->is_frozen\) \{/) {
                        print "#ifdef CONFIG_REKERNEL"
                        print "\t\tif ((t->flags & TF_UPDATE_TXN) &&"
                        print "\t\t    (proc->is_frozen || rekernel_task_frozen(proc->tsk))) {"
                        print "#else"
                        print $0
                        print "#endif /* CONFIG_REKERNEL */"
                        done = 1
                    } else {
                        print
                    }
                }
                ' "$i" > "${i}.tmp" && mv "${i}.tmp" "$i"
            fi
        elif grep -q 'binder_proc_transaction() - sends a transaction to a process and wakes it up' "$i" && \
             grep -q 'binder_enqueue_work_ilocked(&t->work, &node->async_todo);' "$i" && \
             grep -q 'binder_alloc_free_buf(&proc->alloc,' "$i"; then

            release_call=""
            if grep -q 'static inline void binder_release_entire_buffer' "$i"; then
                release_call='binder_release_entire_buffer(proc, NULL, buffer, false);'
            elif grep -q 'binder_transaction_buffer_release(proc, buffer, 0, false);' "$i"; then
                release_call='binder_transaction_buffer_release(proc, buffer, 0, false);'
            elif grep -q 'binder_transaction_buffer_release(proc, buffer, 0, 0);' "$i"; then
                release_call='binder_transaction_buffer_release(proc, buffer, 0, 0);'
            elif grep -q 'binder_transaction_buffer_release(proc, buffer, NULL);' "$i"; then
                release_call='binder_transaction_buffer_release(proc, buffer, NULL);'
            fi

            if [ -n "$release_call" ]; then
                has_buf_pid=0
                has_outstanding=0
                if [ -f "drivers/android/binder_alloc.h" ] && grep -qE '[[:space:]]int[[:space:]]+pid;' "drivers/android/binder_alloc.h"; then
                    has_buf_pid=1
                fi
                if grep -q 'proc->outstanding_txns++;' "$i"; then
                    has_outstanding=1
                fi

                awk -v has_buf_pid="$has_buf_pid" \
                    -v has_outstanding="$has_outstanding" \
                    -v release_call="$release_call" '
                { lines[NR] = $0 }
                END {
                    doc_line = 0
                    pending_line = 0
                    async_enq_line = 0
                    unlock_line = 0

                    for (k = 1; k <= NR; k++) {
                        if (!doc_line && lines[k] ~ /binder_proc_transaction\(\) - sends a transaction to a process and wakes it up/) {
                            doc_line = (k > 1 && lines[k-1] ~ /^[[:space:]]*\/\*\*/) ? k - 1 : k
                        }
                        if (doc_line && !pending_line && lines[k] ~ /bool pending_async = false;/) {
                            pending_line = k
                        }
                        if (pending_line && !async_enq_line && lines[k] ~ /binder_enqueue_work_ilocked\(&t->work,[[:space:]]*&node->async_todo\);/) {
                            async_enq_line = k
                        }
                        if (async_enq_line && !unlock_line && k > async_enq_line && lines[k] ~ /binder_node_unlock\(node\);/) {
                            unlock_line = k
                            break
                        }
                    }

                    if (!doc_line || !pending_line || !async_enq_line || !unlock_line) exit 2

                    for (k = 1; k <= NR; k++) {
                        if (k == doc_line) {
                            print "#ifdef CONFIG_REKERNEL"
                            print "static bool binder_can_update_transaction(struct binder_transaction *t1,"
                            print "\t\t\t\t\t  struct binder_transaction *t2)"
                            print "{"
                            print "\tif (!t1 || !t2 || !t1->buffer || !t2->buffer ||"
                            print "\t    !t1->buffer->target_node || !t2->buffer->target_node ||"
                            print "\t    !t1->to_proc || !t2->to_proc)"
                            print "\t\treturn false;"
                            print "\tif ((t1->flags & t2->flags & (TF_ONE_WAY | REKERNEL_TF_UPDATE_TXN)) !="
                            print "\t    (TF_ONE_WAY | REKERNEL_TF_UPDATE_TXN))"
                            print "\t\treturn false;"
                            if (has_buf_pid == 1) {
                                print "\tif (t1->to_proc->tsk == t2->to_proc->tsk && t1->code == t2->code &&"
                                print "\t    t1->flags == t2->flags && t1->buffer->pid == t2->buffer->pid &&"
                                print "\t    t1->buffer->target_node->ptr == t2->buffer->target_node->ptr &&"
                                print "\t    t1->buffer->target_node->cookie == t2->buffer->target_node->cookie)"
                            } else {
                                print "\tif (t1->to_proc->tsk == t2->to_proc->tsk && t1->code == t2->code &&"
                                print "\t    t1->flags == t2->flags &&"
                                print "\t    t1->buffer->target_node->ptr == t2->buffer->target_node->ptr &&"
                                print "\t    t1->buffer->target_node->cookie == t2->buffer->target_node->cookie)"
                            }
                            print "\t\treturn true;"
                            print "\treturn false;"
                            print "}"
                            print ""
                            print "static struct binder_transaction *"
                            print "binder_find_outdated_transaction_ilocked(struct binder_transaction *t,"
                            print "\t\t\t\t\t struct list_head *target_list)"
                            print "{"
                            print "\tstruct binder_work *w;"
                            print ""
                            print "\tlist_for_each_entry(w, target_list, entry) {"
                            print "\t\tstruct binder_transaction *t_queued;"
                            print ""
                            print "\t\tif (w->type != BINDER_WORK_TRANSACTION)"
                            print "\t\t\tcontinue;"
                            print "\t\tt_queued = container_of(w, struct binder_transaction, work);"
                            print "\t\tif (binder_can_update_transaction(t_queued, t))"
                            print "\t\t\treturn t_queued;"
                            print "\t}"
                            print "\treturn NULL;"
                            print "}"
                            print "#endif /* CONFIG_REKERNEL */"
                            print ""
                        }

                        if (k == async_enq_line) {
                            print "#ifdef CONFIG_REKERNEL"
                            print "\t\tif ((t->flags & REKERNEL_TF_UPDATE_TXN) &&"
                            print "\t\t    rekernel_task_frozen(proc->tsk)) {"
                            print "\t\t\tt_outdated = binder_find_outdated_transaction_ilocked(t,"
                            print "\t\t\t\t\t\t\t&node->async_todo);"
                            print "\t\t\tif (t_outdated) {"
                            print "\t\t\t\tlist_del_init(&t_outdated->work.entry);"
                            if (has_outstanding == 1) {
                                print "\t\t\t\tproc->outstanding_txns--;"
                            }
                            print "\t\t\t}"
                            print "\t\t}"
                            print "#endif /* CONFIG_REKERNEL */"
                        }

                        print lines[k]

                        if (k == pending_line) {
                            print "#ifdef CONFIG_REKERNEL"
                            print "\tstruct binder_transaction *t_outdated = NULL;"
                            print "#endif /* CONFIG_REKERNEL */"
                        }

                        if (k == unlock_line) {
                            print ""
                            print "#ifdef CONFIG_REKERNEL"
                            print "\tif (t_outdated) {"
                            print "\t\tstruct binder_buffer *buffer = t_outdated->buffer;"
                            print ""
                            print "\t\tt_outdated->buffer = NULL;"
                            print "\t\tbuffer->transaction = NULL;"
                            print "\t\t" release_call
                            print "\t\tbinder_alloc_free_buf(&proc->alloc, buffer);"
                            print "\t\tkfree(t_outdated);"
                            print "\t\tbinder_stats_deleted(BINDER_STAT_TRANSACTION);"
                            print "\t}"
                            print "#endif /* CONFIG_REKERNEL */"
                        }
                    }
                }
                ' "$i" > "${i}.tmp" && mv "${i}.tmp" "$i" || rm -f "${i}.tmp"
            fi
        fi

        grep -q 'rekernel_binder_transaction' "$i" || { echo "Error: Failed to patch $i" >&2; exit 1; }
        ;;

    ## android/binder_alloc.c
    drivers/android/binder_alloc.c)
        awk '
        {
            print
            if (!done && $0 ~ /#include "binder_alloc\.h"/) {
                print "#ifdef CONFIG_REKERNEL"
                print "#include <net/rekernel.h>"
                print "#endif /* CONFIG_REKERNEL */"
                done = 1
            }
        }
        END { if (!done) exit 2 }
        ' "$i" > "${i}.tmp" && mv "${i}.tmp" "$i"

        awk '
        { lines[NR] = $0 }
        END {
            in_fn = 0
            target = 0
            for (k = 1; k <= NR; k++) {
                if (lines[k] ~ /binder_alloc_new_buf_locked\(/) {
                    in_fn = 1
                }
                if (!in_fn) continue
                if (lines[k] ~ /if[[:space:]]*\([[:space:]]*is_async[[:space:]]*&&/) {
                    has_free_check = 0
                    has_enospc = 0
                    for (j = k; j <= k + 10 && j <= NR; j++) {
                        if (lines[j] ~ /alloc->free_async_space[[:space:]]*</ && lines[j] !~ /3[[:space:]]*\*/) {
                            has_free_check = 1
                        }
                        if (lines[j] ~ /ERR_PTR\(-ENOSPC\)/) {
                            has_enospc = 1
                            break
                        }
                    }
                    if (has_free_check && has_enospc) {
                        target = k
                        break
                    }
                }
            }
            if (!target) exit 2
            for (k = 1; k <= NR; k++) {
                if (k == target) {
                    print "#ifdef CONFIG_REKERNEL"
                    print "\trekernel_binder_alloc_buf(alloc->pid, alloc->free_async_space,"
                    print "\t\t\t\t  size + sizeof(struct binder_buffer), is_async);"
                    print "#endif /* CONFIG_REKERNEL */"
                }
                print lines[k]
            }
        }
        ' "$i" > "${i}.tmp" && mv "${i}.tmp" "$i"

        grep -q 'rekernel_binder_alloc_buf' "$i" || { echo "Error: Failed to patch $i" >&2; exit 1; }
        ;;

    # kernel/ changes
    ## signal.c
    kernel/signal.c)
        if grep -q '#include <asm/cacheflush.h>' "$i"; then
            inc_anchor='#include <asm/cacheflush.h>'
        elif grep -q '#include <linux/freezer.h>' "$i"; then
            inc_anchor='#include <linux/freezer.h>'
        else
            echo "Error: Could not find include anchor in $i" >&2
            exit 1
        fi

        awk -v anchor="$inc_anchor" '
        {
            print
            if (!done && index($0, anchor) > 0) {
                print "#ifdef CONFIG_REKERNEL"
                print "#include <net/rekernel.h>"
                print "#endif /* CONFIG_REKERNEL */"
                done = 1
            }
        }
        END { if (!done) exit 2 }
        ' "$i" > "${i}.tmp" && mv "${i}.tmp" "$i"

        awk '
        {
            if ($0 ~ /^int[[:space:]]+do_send_sig_info\(/) {
                in_fn = 1
            }
            if (in_fn && !done && $0 ~ /if[[:space:]]*\([[:space:]]*lock_task_sighand\(p,[[:space:]]*&flags\)\)/) {
                print "#ifdef CONFIG_REKERNEL"
                print "\trekernel_signal_report(sig, current, p);"
                print "#endif /* CONFIG_REKERNEL */"
                done = 1
                in_fn = 0
            }
            print
        }
        END { if (!done) exit 2 }
        ' "$i" > "${i}.tmp" && mv "${i}.tmp" "$i"

        grep -q 'rekernel_signal_report' "$i" || { echo "Error: Failed to patch $i" >&2; exit 1; }
        ;;
    esac

done
