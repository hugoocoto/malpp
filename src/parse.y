%code requires {
#include <stddef.h>

typedef struct {
        char *text;
        int is_str;
        int is_lval;
} MalExpr;

typedef struct {
        char *key;
        MalExpr val;
} MalOpt;

typedef struct {
        MalOpt *items;
        size_t len;
        size_t cap;
} MalOptList;

typedef struct {
        char *iter;
        char *start;
        MalExpr limit;
} MalDim;

typedef struct {
        MalDim *items;
        size_t len;
        size_t cap;
} MalDimList;

typedef struct {
        char *kind;
        char *target;
        MalOptList opts;
} MalClause;

typedef struct {
        MalClause *items;
        size_t len;
        size_t cap;
} MalClauseList;
}

%code {
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>

#include "lex.h"
#include "shared.h"

void yyerror(const char *msg);
static void emit(const char *fmt, ...);

static int has_explicit_init = 0;
static int loop_counter = 0;
static int current_loop_id = 0;
static int current_loop_is_nd = 0;
static int current_loop_is_opt = 0;

static int pending_auto_loop_close = 0;
static int auto_loop_id = 0;
static char auto_loop_indent[64];

static char *
xasprintf(const char *fmt, ...)
{
        va_list ap, ap2;
        int n;
        char *buf;

        va_start(ap, fmt);
        va_copy(ap2, ap);
        n = vsnprintf(NULL, 0, fmt, ap);
        va_end(ap);
        if (n < 0) {
                va_end(ap2);
                abort();
        }
        buf = malloc((size_t) n + 1);
        if (!buf) {
                va_end(ap2);
                abort();
        }
        vsnprintf(buf, (size_t) n + 1, fmt, ap2);
        va_end(ap2);
        return buf;
}

static MalExpr
make_expr(char *text, int is_str, int is_lval)
{
        MalExpr e;
        e.text = text;
        e.is_str = is_str;
        e.is_lval = is_lval;
        return e;
}

static void
free_expr(MalExpr e)
{
        free(e.text);
}

static void
free_opt(MalOpt o)
{
        free(o.key);
        free_expr(o.val);
}

static MalOptList
optlist_empty(void)
{
        MalOptList l = { NULL, 0, 0 };
        return l;
}

static MalOptList
optlist_push(MalOptList l, MalOpt o)
{
        if (l.len == l.cap) {
                size_t ncap = l.cap ? l.cap * 2 : 4;
                MalOpt *nitems = realloc(l.items, ncap * sizeof *nitems);
                if (!nitems) abort();
                l.items = nitems;
                l.cap = ncap;
        }
        l.items[l.len++] = o;
        return l;
}

static void
free_optlist(MalOptList l)
{
        size_t i;
        for (i = 0; i < l.len; i++) free_opt(l.items[i]);
        free(l.items);
}

static void
free_dim(MalDim d)
{
        free(d.iter);
        free(d.start);
        free_expr(d.limit);
}

static MalDimList
dimlist_push(MalDimList l, MalDim d)
{
        if (l.len == l.cap) {
                size_t ncap = l.cap ? l.cap * 2 : 4;
                MalDim *nitems = realloc(l.items, ncap * sizeof *nitems);
                if (!nitems) abort();
                l.items = nitems;
                l.cap = ncap;
        }
        l.items[l.len++] = d;
        return l;
}

static void
free_dimlist(MalDimList l)
{
        size_t i;
        for (i = 0; i < l.len; i++) free_dim(l.items[i]);
        free(l.items);
}

static void
free_clause(MalClause c)
{
        free(c.kind);
        free(c.target);
        free_optlist(c.opts);
}

static MalClauseList
clauselist_empty(void)
{
        MalClauseList l = { NULL, 0, 0 };
        return l;
}

static MalClauseList
clauselist_push(MalClauseList l, MalClause c)
{
        if (l.len == l.cap) {
                size_t ncap = l.cap ? l.cap * 2 : 4;
                MalClause *nitems = realloc(l.items, ncap * sizeof *nitems);
                if (!nitems) abort();
                l.items = nitems;
                l.cap = ncap;
        }
        l.items[l.len++] = c;
        return l;
}

static void
free_clauselist(MalClauseList l)
{
        size_t i;
        for (i = 0; i < l.len; i++) free_clause(l.items[i]);
        free(l.items);
}

static void
format_handle(char *buf, size_t sz, int need_base)
{
        if (need_base && current_loop_is_nd) {
                if (current_loop_is_opt)
                        snprintf(buf, sz, "mal_for_nd_base(*malpp_f_%d)", current_loop_id);
                else
                        snprintf(buf, sz, "mal_for_nd_base(malpp_f_%d)", current_loop_id);
        } else {
                if (current_loop_is_opt)
                        snprintf(buf, sz, "*malpp_f_%d", current_loop_id);
                else
                        snprintf(buf, sz, "malpp_f_%d", current_loop_id);
        }
}

static int
require_loop(const char *dir)
{
        if (current_loop_id == 0) {
                char msg[128];
                snprintf(msg, sizeof msg, "'%s' directive used outside any loop", dir);
                yyerror(msg);
                return -1;
        }
        return 0;
}

static const char *
map_resize_policy(const char *name)
{
        if (strcasecmp(name, "auto") == 0) return "MAL_RESIZE_POLICY_AUTO";
        if (strcasecmp(name, "throughput") == 0) return "MAL_RESIZE_POLICY_THROUGHPUT";
        if (strcasecmp(name, "efficiency") == 0 || strcasecmp(name, "energy") == 0)
                return "MAL_RESIZE_POLICY_EFFICIENCY";
        if (strcasecmp(name, "fixed") == 0 || strcasecmp(name, "fixed_sequence") == 0)
                return "MAL_RESIZE_POLICY_FIXED_SEQUENCE";
        if (strcasecmp(name, "cost") == 0) return "MAL_RESIZE_POLICY_COST";
        if (strcasecmp(name, "custom") == 0) return "MAL_RESIZE_POLICY_CUSTOM";
        return NULL;
}

static const char *
map_mpi_op(const char *name)
{
        if (strcasecmp(name, "sum") == 0) return "MPI_SUM";
        if (strcasecmp(name, "prod") == 0) return "MPI_PROD";
        if (strcasecmp(name, "min") == 0) return "MPI_MIN";
        if (strcasecmp(name, "max") == 0) return "MPI_MAX";
        if (strcasecmp(name, "land") == 0) return "MPI_LAND";
        if (strcasecmp(name, "lor") == 0) return "MPI_LOR";
        if (strcasecmp(name, "band") == 0) return "MPI_BAND";
        if (strcasecmp(name, "bor") == 0) return "MPI_BOR";
        if (strcasecmp(name, "bxor") == 0) return "MPI_BXOR";
        if (strncmp(name, "MPI_", 4) == 0) return name;
        return NULL;
}

static const char *
map_attach_policy(const char *name)
{
        if (strcasecmp(name, "partitioned") == 0) return "MAL_ATTACH_PARTITIONED";
        if (strcasecmp(name, "shared_active") == 0) return "MAL_ATTACH_SHARED_ACTIVE";
        if (strcasecmp(name, "shared_all") == 0) return "MAL_ATTACH_SHARED_ALL";
        return NULL;
}

static const char *
map_exec_mode(const char *name)
{
        if (strcasecmp(name, "inherit") == 0) return "MAL_ATTACH_INHERIT";
        if (strcasecmp(name, "sync") == 0) return "MAL_ATTACH_SYNC";
        if (strcasecmp(name, "async") == 0) return "MAL_ATTACH_ASYNC";
        return NULL;
}

static const char *
map_access_mode(const char *name)
{
        if (strcasecmp(name, "rw") == 0 || strcasecmp(name, "read_write") == 0)
                return "MAL_ACCESS_READ_WRITE";
        if (strcasecmp(name, "ro") == 0 || strcasecmp(name, "read_only") == 0)
                return "MAL_ACCESS_READ_ONLY";
        return NULL;
}

static int
emit_attach_acc(const char *var, const MalOptList *opts, size_t start_idx)
{
        const char *op = NULL;
        const char *result = NULL;
        char handle[64];
        size_t i;

        if (require_loop("acc") != 0) return -1;

        for (i = start_idx; i < opts->len; i++) {
                const MalOpt *o = &opts->items[i];
                if (o->key == NULL) {
                        const char *mapped = map_mpi_op(o->val.text);
                        if (mapped) {
                                op = mapped;
                        } else {
                                char msg[128];
                                snprintf(msg, sizeof msg, "unknown acc option '%s'", o->val.text);
                                yyerror(msg);
                                return -1;
                        }
                } else if (strcasecmp(o->key, "op") == 0) {
                        op = map_mpi_op(o->val.text);
                        if (!op) {
                                char msg[128];
                                snprintf(msg, sizeof msg, "unknown reduction op '%s'", o->val.text);
                                yyerror(msg);
                                return -1;
                        }
                } else if (strcasecmp(o->key, "result") == 0) {
                        result = o->val.text;
                } else {
                        char msg[128];
                        snprintf(msg, sizeof msg, "unknown acc option '%s'", o->key);
                        yyerror(msg);
                        return -1;
                }
        }

        if (op == NULL) {
                format_handle(handle, sizeof handle, 0);
                if (result == NULL)
                        emit("mal_attach_acc(%s, &%s);", handle, var);
                else
                        emit("mal_attach_acc(%s, &%s, %s);", handle, var, result);
        } else {
                format_handle(handle, sizeof handle, 1);
                emit("mal_attach_acc(%s, &%s, MpiType<std::decay_t<decltype(%s)>>::value(), %s, %s);",
                        handle, var, var, op, result ? result : "0");
        }
        return 0;
}

static int
parse_vecmat_opts(const char *kind, const MalOptList *opts, size_t start_idx,
                  const char **elem, const char **result, const char **policy,
                  const char **exec_mode, const char **access_mode)
{
        size_t i;
        *elem = NULL;
        *result = NULL;
        *policy = NULL;
        *exec_mode = NULL;
        *access_mode = NULL;

        for (i = start_idx; i < opts->len; i++) {
                const MalOpt *o = &opts->items[i];
                if (o->key == NULL) {
                        const char *m;
                        if ((m = map_attach_policy(o->val.text)) != NULL)
                                *policy = m;
                        else if ((m = map_exec_mode(o->val.text)) != NULL)
                                *exec_mode = m;
                        else if ((m = map_access_mode(o->val.text)) != NULL)
                                *access_mode = m;
                        else {
                                char msg[128];
                                snprintf(msg, sizeof msg, "unknown %s option '%s'", kind, o->val.text);
                                yyerror(msg);
                                return -1;
                        }
                } else if (strcasecmp(o->key, "result") == 0) {
                        *result = o->val.text;
                } else if (strcasecmp(o->key, "elem") == 0) {
                        *elem = o->val.text;
                } else if (strcasecmp(o->key, "policy") == 0) {
                        *policy = map_attach_policy(o->val.text);
                        if (!*policy) {
                                char msg[128];
                                snprintf(msg, sizeof msg, "unknown attach policy '%s'", o->val.text);
                                yyerror(msg);
                                return -1;
                        }
                } else if (strcasecmp(o->key, "exec") == 0) {
                        *exec_mode = map_exec_mode(o->val.text);
                        if (!*exec_mode) {
                                char msg[128];
                                snprintf(msg, sizeof msg, "unknown exec mode '%s'", o->val.text);
                                yyerror(msg);
                                return -1;
                        }
                } else if (strcasecmp(o->key, "access") == 0) {
                        *access_mode = map_access_mode(o->val.text);
                        if (!*access_mode) {
                                char msg[128];
                                snprintf(msg, sizeof msg, "unknown access mode '%s'", o->val.text);
                                yyerror(msg);
                                return -1;
                        }
                } else {
                        char msg[128];
                        snprintf(msg, sizeof msg, "unknown %s option '%s'", kind, o->key);
                        yyerror(msg);
                        return -1;
                }
        }
        return 0;
}

static int
emit_attach_vec(const char *ptr, const char *total_n, const MalOptList *opts, size_t start_idx)
{
        const char *elem, *result, *policy, *exec_mode, *access_mode;
        char *elem_buf = NULL;
        char handle[64];

        if (require_loop("vec") != 0) return -1;
        if (parse_vecmat_opts("vec", opts, start_idx, &elem, &result, &policy, &exec_mode, &access_mode) != 0)
                return -1;

        if (!elem) {
                elem_buf = xasprintf("sizeof(*(%s))", ptr);
                elem = elem_buf;
        }
        format_handle(handle, sizeof handle, 0);

        if (access_mode) {
                emit("mal_attach_vec(%s, (void **)&%s, %s, %s, %s, %s, %s, %s);",
                        handle, ptr, elem, total_n,
                        result ? result : "-1",
                        policy ? policy : "MAL_ATTACH_PARTITIONED",
                        exec_mode ? exec_mode : "MAL_ATTACH_INHERIT",
                        access_mode);
        } else if (exec_mode) {
                emit("mal_attach_vec(%s, (void **)&%s, %s, %s, %s, %s, %s);",
                        handle, ptr, elem, total_n,
                        result ? result : "-1",
                        policy ? policy : "MAL_ATTACH_PARTITIONED",
                        exec_mode);
        } else if (policy) {
                emit("mal_attach_vec(%s, (void **)&%s, %s, %s, %s, %s);",
                        handle, ptr, elem, total_n,
                        result ? result : "-1",
                        policy);
        } else if (result) {
                emit("mal_attach_vec(%s, (void **)&%s, %s, %s, %s);",
                        handle, ptr, elem, total_n, result);
        } else {
                emit("mal_attach_vec(%s, (void **)&%s, %s, %s);",
                        handle, ptr, elem, total_n);
        }

        free(elem_buf);
        return 0;
}

static int
emit_attach_mat(const char *ptr, const char *rows, const char *cols, const MalOptList *opts, size_t start_idx)
{
        const char *elem, *result, *policy, *exec_mode, *access_mode;
        char *elem_buf = NULL;
        char handle[64];

        if (require_loop("mat") != 0) return -1;
        if (parse_vecmat_opts("mat", opts, start_idx, &elem, &result, &policy, &exec_mode, &access_mode) != 0)
                return -1;

        if (!elem) {
                elem_buf = xasprintf("sizeof(*(%s))", ptr);
                elem = elem_buf;
        }
        format_handle(handle, sizeof handle, 0);

        if (access_mode) {
                emit("mal_attach_mat(%s, (void **)&%s, %s, %s, %s, %s, %s, %s, %s);",
                        handle, ptr, elem, rows, cols,
                        result ? result : "-1",
                        policy ? policy : "MAL_ATTACH_PARTITIONED",
                        exec_mode ? exec_mode : "MAL_ATTACH_INHERIT",
                        access_mode);
        } else if (exec_mode) {
                emit("mal_attach_mat(%s, (void **)&%s, %s, %s, %s, %s, %s, %s);",
                        handle, ptr, elem, rows, cols,
                        result ? result : "-1",
                        policy ? policy : "MAL_ATTACH_PARTITIONED",
                        exec_mode);
        } else if (policy) {
                emit("mal_attach_mat(%s, (void **)&%s, %s, %s, %s, %s, %s);",
                        handle, ptr, elem, rows, cols,
                        result ? result : "-1",
                        policy);
        } else if (result) {
                emit("mal_attach_mat(%s, (void **)&%s, %s, %s, %s, %s);",
                        handle, ptr, elem, rows, cols, result);
        } else {
                emit("mal_attach_mat(%s, (void **)&%s, %s, %s, %s);",
                        handle, ptr, elem, rows, cols);
        }

        free(elem_buf);
        return 0;
}

static int
emit_attach_csr(const char *val, const char *col, const char *row_ptr, const char *n_rows, const char *nnz)
{
        char handle[64];
        if (require_loop("csr") != 0) return -1;
        format_handle(handle, sizeof handle, 1);
        emit("mal_attach_csr(%s, (void **)&%s, sizeof(*(%s)), (void **)&%s, sizeof(*(%s)), %s, %s, %s);",
                handle, val, val, col, col, row_ptr, n_rows, nnz);
        return 0;
}

static int
emit_inline_clause(const MalClause *c)
{
        if (strcasecmp(c->kind, "acc") == 0) {
                if (!c->target) {
                        yyerror("acc clause requires a variable name");
                        return -1;
                }
                return emit_attach_acc(c->target, &c->opts, 0);
        }
        if (strcasecmp(c->kind, "vec") == 0) {
                if (!c->target || c->opts.len < 1 || c->opts.items[0].key != NULL) {
                        yyerror("vec clause syntax: vec=ptr(total_n [, options...])");
                        return -1;
                }
                return emit_attach_vec(c->target, c->opts.items[0].val.text, &c->opts, 1);
        }
        if (strcasecmp(c->kind, "mat") == 0) {
                if (!c->target || c->opts.len < 2 || c->opts.items[0].key != NULL || c->opts.items[1].key != NULL) {
                        yyerror("mat clause syntax: mat=ptr(rows, cols [, options...])");
                        return -1;
                }
                return emit_attach_mat(c->target, c->opts.items[0].val.text, c->opts.items[1].val.text, &c->opts, 2);
        }
        if (strcasecmp(c->kind, "csr") == 0) {
                if (c->target != NULL || c->opts.len != 5) {
                        yyerror("csr clause syntax: csr=(val, col, row_ptr, n_rows, nnz)");
                        return -1;
                }
                for (size_t i = 0; i < 5; i++) {
                        if (c->opts.items[i].key != NULL) {
                                yyerror("csr clause takes 5 positional arguments");
                                return -1;
                        }
                }
                if (!c->opts.items[0].val.is_lval || !c->opts.items[1].val.is_lval) {
                        yyerror("csr values and col_indices must be modifiable pointer variables");
                        return -1;
                }
                return emit_attach_csr(c->opts.items[0].val.text, c->opts.items[1].val.text,
                                       c->opts.items[2].val.text, c->opts.items[3].val.text,
                                       c->opts.items[4].val.text);
        }

        {
                char msg[128];
                snprintf(msg, sizeof msg, "unknown loop clause '%s'", c->kind);
                yyerror(msg);
                return -1;
        }
}

static int
emit_loop(const MalDimList *dims, const MalClauseList *clauses)
{
        int id = ++loop_counter;
        size_t i;

        current_loop_id = id;

        if (dims->len == 1 && dims->items[0].start == NULL) {
                const MalDim *d = &dims->items[0];
                if (!d->limit.is_lval) {
                        yyerror("1D loop limit must be a modifiable long variable");
                        return -1;
                }
                current_loop_is_nd = 0;
                if (has_explicit_init) {
                        current_loop_is_opt = 0;
                        emit("auto malpp_max_%d = %s;", id, d->limit.text);
                        emit("MalFor malpp_f_%d = mal_for(malpp_max_%d, &%s, &%s);", id, id, d->iter, d->limit.text);
                } else {
                        current_loop_is_opt = 1;
                        emit("std::optional<MalFor> malpp_f_%d;", id);
                        emit("auto malpp_max_%d = %s;", id, d->limit.text);
                        emit("for (int malpp_i_%d = 0; malpp_i_%d <= 2; malpp_i_%d++)", id, id, id);
                        emit("if (malpp_i_%d == 0) { mal_init(); malpp_f_%d.emplace(mal_for(malpp_max_%d, &%s, &%s));",
                                id, id, id, d->iter, d->limit.text);
                        pending_auto_loop_close = 1;
                        auto_loop_id = id;
                        snprintf(auto_loop_indent, sizeof auto_loop_indent, "%s", directive_indent);
                }
        } else {
                current_loop_is_nd = 1;
                if (has_explicit_init) {
                        current_loop_is_opt = 0;
                } else {
                        current_loop_is_opt = 1;
                        emit("std::optional<MalForND> malpp_f_%d;", id);
                }
                emit("const long malpp_starts_%d[] = { ", id);
                for (i = 0; i < dims->len; i++) {
                        const char *st = dims->items[i].start ? dims->items[i].start : dims->items[i].iter;
                        fprintf(yyout, "%s(long)(%s)", i ? ", " : "", st);
                }
                fprintf(yyout, " };");
                emit("const long malpp_limits_%d[] = { ", id);
                for (i = 0; i < dims->len; i++)
                        fprintf(yyout, "%s(long)(%s)", i ? ", " : "", dims->items[i].limit.text);
                fprintf(yyout, " };");
                emit("long *malpp_iters_%d[] = { ", id);
                for (i = 0; i < dims->len; i++)
                        fprintf(yyout, "%s&%s", i ? ", " : "", dims->items[i].iter);
                fprintf(yyout, " };");

                if (has_explicit_init) {
                        emit("MalForND malpp_f_%d = mal_for_nd_begin(malpp_iters_%d, malpp_starts_%d, malpp_limits_%d, %zu);",
                                id, id, id, id, dims->len);
                } else {
                        emit("for (int malpp_i_%d = 0; malpp_i_%d <= 2; malpp_i_%d++)", id, id, id);
                        emit("if (malpp_i_%d == 0) { mal_init(); malpp_f_%d.emplace(mal_for_nd_begin(malpp_iters_%d, malpp_starts_%d, malpp_limits_%d, %zu));",
                                id, id, id, id, id, dims->len);
                        pending_auto_loop_close = 1;
                        auto_loop_id = id;
                        snprintf(auto_loop_indent, sizeof auto_loop_indent, "%s", directive_indent);
                }
        }

        for (i = 0; i < clauses->len; i++) {
                if (emit_inline_clause(&clauses->items[i]) != 0)
                        return -1;
        }
        return 0;
}

static int
emit_sync(const char *target, const char *count, const MalOptList *opts)
{
        const char *op = NULL;
        char handle[64];
        size_t i;

        if (require_loop("sync") != 0) return -1;

        for (i = 0; i < opts->len; i++) {
                const MalOpt *o = &opts->items[i];
                if (o->key == NULL) {
                        op = map_mpi_op(o->val.text);
                        if (!op) {
                                char msg[128];
                                snprintf(msg, sizeof msg, "unknown sync option '%s'", o->val.text);
                                yyerror(msg);
                                return -1;
                        }
                } else if (strcasecmp(o->key, "op") == 0) {
                        op = map_mpi_op(o->val.text);
                        if (!op) {
                                char msg[128];
                                snprintf(msg, sizeof msg, "unknown reduction op '%s'", o->val.text);
                                yyerror(msg);
                                return -1;
                        }
                } else {
                        char msg[128];
                        snprintf(msg, sizeof msg, "unknown sync option '%s'", o->key);
                        yyerror(msg);
                        return -1;
                }
        }

        format_handle(handle, sizeof handle, 0);
        if (count == NULL) {
                if (op)
                        emit("mal_sync(%s, &%s, 1, %s);", handle, target, op);
                else
                        emit("mal_sync(%s, &%s, 1);", handle, target);
        } else {
                if (op)
                        emit("mal_sync(%s, %s, (int)(%s), %s);", handle, target, count, op);
                else
                        emit("mal_sync(%s, %s, (int)(%s));", handle, target, count);
        }
        return 0;
}

static int
emit_bcast(const char *target, const char *count, const MalOptList *opts)
{
        const char *root = NULL;
        size_t i;

        for (i = 0; i < opts->len; i++) {
                const MalOpt *o = &opts->items[i];
                if (o->key != NULL && strcasecmp(o->key, "root") == 0) {
                        root = o->val.text;
                } else {
                        char msg[128];
                        snprintf(msg, sizeof msg, "unknown bcast option '%s'", o->key ? o->key : o->val.text);
                        yyerror(msg);
                        return -1;
                }
        }

        if (count == NULL) {
                if (root)
                        emit("mal_bcast(%s, %s);", target, root);
                else
                        emit("mal_bcast(%s);", target);
        } else {
                if (root)
                        emit("mal_bcast(%s, (int)(%s), %s);", target, count, root);
                else
                        emit("mal_bcast(%s, (int)(%s));", target, count);
        }
        return 0;
}

static int
emit_step(const char *buf, const char *total_n, const MalOptList *opts)
{
        const char *elem = NULL;
        char *elem_buf = NULL;
        char handle[64];
        size_t i;

        if (require_loop("step") != 0) return -1;

        for (i = 0; i < opts->len; i++) {
                const MalOpt *o = &opts->items[i];
                if (o->key != NULL && strcasecmp(o->key, "elem") == 0) {
                        elem = o->val.text;
                } else {
                        char msg[128];
                        snprintf(msg, sizeof msg, "unknown step option '%s'", o->key ? o->key : o->val.text);
                        yyerror(msg);
                        return -1;
                }
        }

        if (!elem) {
                elem_buf = xasprintf("sizeof(*(%s))", buf);
                elem = elem_buf;
        }
        format_handle(handle, sizeof handle, 1);
        emit("mal_step(%s, %s, %s, %s);", handle, buf, elem, total_n);
        free(elem_buf);
        return 0;
}

static int
emit_resize_enabled(const char *val)
{
        if (strcasecmp(val, "on") == 0 || strcasecmp(val, "true") == 0 || strcmp(val, "1") == 0)
                emit("mal_set_resize_enabled(true);");
        else if (strcasecmp(val, "off") == 0 || strcasecmp(val, "false") == 0 || strcmp(val, "0") == 0)
                emit("mal_set_resize_enabled(false);");
        else
                emit("mal_set_resize_enabled(%s);", val);
        return 0;
}

void
flush_auto_loop_close(const char *next_indent)
{
        if (!pending_auto_loop_close) return;
        pending_auto_loop_close = 0;
        fprintf(yyout, "}\n%selse if (malpp_i_%d == 2) { mal_finalize(); }\n%selse\n%s",
                auto_loop_indent, auto_loop_id, auto_loop_indent, next_indent);
}
}

%define api.token.prefix {TOK_}
%define parse.error detailed

%union {
        char *str;
        MalExpr expr;
        MalOpt opt;
        MalOptList opts;
        MalDim dim;
        MalDimList dims;
        MalClause clause;
        MalClauseList clauses;
}

%token INIT "init"
%token FINALIZE "finalize"
%token DECIDE "decide"
%token STATE "state"
%token STATE_PLUGIN "state_plugin"
%token RESIZE "resize"
%token MIN_HORIZON "min_horizon"
%token LOOP "loop"
%token CHECK "check"
%token HORIZON "horizon"
%token STEP "step"
%token ACC "acc"
%token VEC "vec"
%token MAT "mat"
%token CSR "csr"
%token SYNC "sync"
%token BCAST "bcast"
%token SINGLE "single"
%token RANK "rank"
%token ARROW "->"
%token SCOPE "::"
%token EOL "end of line"
%token <str> ID "identifier"
%token <str> INT "integer"
%token <str> STRING "string"

%type <str> lval dim_start expr_csv
%type <expr> primary_expr postfix_expr unary_expr mul_expr add_expr expr
%type <opt> opt csv_item
%type <opts> opt_list csv_items opt_csv_tail
%type <dim> dim
%type <dims> dims
%type <clause> loop_clause
%type <clauses> loop_clauses

%destructor { free($$); } <str>
%destructor { free_expr($$); } <expr>
%destructor { free_opt($$); } <opt>
%destructor { free_optlist($$); } <opts>
%destructor { free_dim($$); } <dim>
%destructor { free_dimlist($$); } <dims>
%destructor { free_clause($$); } <clause>
%destructor { free_clauselist($$); } <clauses>

%%

input
        : %empty
        | input line
        ;

line
        : directive EOL { fputc('\n', yyout); }
        ;

opt_eq
        : %empty
        | '='
        ;

directive
        : INIT {
                has_explicit_init = 1;
                emit("mal_init();");
        }
        | INIT ID {
                const char *pol = map_resize_policy($2);
                if (!pol) {
                        char msg[128];
                        snprintf(msg, sizeof msg, "unknown resize policy '%s'", $2);
                        free($2);
                        yyerror(msg);
                        YYERROR;
                }
                has_explicit_init = 1;
                emit("mal_init(%s);", pol);
                free($2);
        }
        | INIT ID '=' ID {
                if (strcasecmp($2, "policy") != 0) {
                        char msg[128];
                        snprintf(msg, sizeof msg, "unknown init option '%s'", $2);
                        free($2); free($4);
                        yyerror(msg);
                        YYERROR;
                }
                const char *pol = map_resize_policy($4);
                if (!pol) {
                        char msg[128];
                        snprintf(msg, sizeof msg, "unknown resize policy '%s'", $4);
                        free($2); free($4);
                        yyerror(msg);
                        YYERROR;
                }
                has_explicit_init = 1;
                emit("mal_init(%s);", pol);
                free($2); free($4);
        }
        | FINALIZE {
                emit("mal_finalize();");
        }
        | DECIDE '=' expr {
                emit("mal_set_decide_resize_func(%s);", $3.text);
                free_expr($3);
        }
        | DECIDE '=' expr ':' expr {
                emit("mal_set_decide_resize_plugin(%s, %s);", $3.text, $5.text);
                free_expr($3); free_expr($5);
        }
        | STATE '=' expr ',' expr {
                if ($3.is_str || $5.is_str)
                        emit("mal_set_decide_resize_state_plugin(%s, %s);", $3.text, $5.text);
                else
                        emit("mal_set_decide_resize_state_funcs(%s, %s);", $3.text, $5.text);
                free_expr($3); free_expr($5);
        }
        | STATE_PLUGIN '=' expr ',' expr {
                emit("mal_set_decide_resize_state_plugin(%s, %s);", $3.text, $5.text);
                free_expr($3); free_expr($5);
        }
        | RESIZE opt_eq expr {
                emit_resize_enabled($3.text);
                free_expr($3);
        }
        | MIN_HORIZON opt_eq expr {
                emit("mal_set_resize_min_horizon_epochs(%s);", $3.text);
                free_expr($3);
        }
        | LOOP dims loop_clauses {
                int rc = emit_loop(&$2, &$3);
                free_dimlist($2);
                free_clauselist($3);
                if (rc != 0) YYERROR;
        }
        | CHECK {
                char handle[64];
                if (require_loop("check") != 0) YYERROR;
                format_handle(handle, sizeof handle, 0);
                emit("mal_check_for(%s);", handle);
        }
        | HORIZON opt_eq expr {
                emit("mal_loop_horizon(%s);", $3.text);
                free_expr($3);
        }
        | STEP expr ',' expr opt_list {
                int rc = emit_step($2.text, $4.text, &$5);
                free_expr($2); free_expr($4); free_optlist($5);
                if (rc != 0) YYERROR;
        }
        | ACC opt_eq lval opt_list {
                int rc = emit_attach_acc($3, &$4, 0);
                free($3); free_optlist($4);
                if (rc != 0) YYERROR;
        }
        | VEC opt_eq lval '(' expr opt_csv_tail ')' opt_list {
                MalOptList all = $6;
                size_t i;
                for (i = 0; i < $8.len; i++) all = optlist_push(all, $8.items[i]);
                free($8.items);
                int rc = emit_attach_vec($3, $5.text, &all, 0);
                free($3); free_expr($5); free_optlist(all);
                if (rc != 0) YYERROR;
        }
        | MAT opt_eq lval '(' expr ',' expr opt_csv_tail ')' opt_list {
                MalOptList all = $8;
                size_t i;
                for (i = 0; i < $10.len; i++) all = optlist_push(all, $10.items[i]);
                free($10.items);
                int rc = emit_attach_mat($3, $5.text, $7.text, &all, 0);
                free($3); free_expr($5); free_expr($7); free_optlist(all);
                if (rc != 0) YYERROR;
        }
        | CSR opt_eq lval ',' lval ',' expr ',' expr ',' expr {
                int rc = emit_attach_csr($3, $5, $7.text, $9.text, $11.text);
                free($3); free($5); free_expr($7); free_expr($9); free_expr($11);
                if (rc != 0) YYERROR;
        }
        | CSR opt_eq '(' lval ',' lval ',' expr ',' expr ',' expr ')' {
                int rc = emit_attach_csr($4, $6, $8.text, $10.text, $12.text);
                free($4); free($6); free_expr($8); free_expr($10); free_expr($12);
                if (rc != 0) YYERROR;
        }
        | SYNC expr opt_list {
                int rc = emit_sync($2.text, NULL, &$3);
                free_expr($2); free_optlist($3);
                if (rc != 0) YYERROR;
        }
        | SYNC expr ',' expr opt_list {
                int rc = emit_sync($2.text, $4.text, &$5);
                free_expr($2); free_expr($4); free_optlist($5);
                if (rc != 0) YYERROR;
        }
        | BCAST expr opt_list {
                int rc = emit_bcast($2.text, NULL, &$3);
                free_expr($2); free_optlist($3);
                if (rc != 0) YYERROR;
        }
        | BCAST expr ',' expr opt_list {
                int rc = emit_bcast($2.text, $4.text, &$5);
                free_expr($2); free_expr($4); free_optlist($5);
                if (rc != 0) YYERROR;
        }
        | SINGLE {
                emit("if (mal_rank() == 0)");
        }
        | SINGLE '=' expr {
                emit("if (mal_rank() == (%s))", $3.text);
                free_expr($3);
        }
        | RANK opt_eq expr {
                emit("if (mal_rank() == (%s))", $3.text);
                free_expr($3);
        }
        ;

dims
        : dim {
                MalDimList l = { NULL, 0, 0 };
                $$ = dimlist_push(l, $1);
        }
        | dims ',' dim {
                $$ = dimlist_push($1, $3);
        }
        ;

dim
        : ID ARROW expr {
                $$.iter = $1;
                $$.start = NULL;
                $$.limit = $3;
        }
        | ID '=' dim_start ARROW expr {
                $$.iter = $1;
                $$.start = $3;
                $$.limit = $5;
        }
        ;

dim_start
        : ID            { $$ = $1; }
        | INT           { $$ = $1; }
        | '-' INT       { $$ = xasprintf("-%s", $2); free($2); }
        | '(' expr ')'  { $$ = $2.text; }
        ;

loop_clauses
        : %empty { $$ = clauselist_empty(); }
        | loop_clauses loop_clause { $$ = clauselist_push($1, $2); }
        ;

loop_clause
        : ID '=' lval {
                $$.kind = $1;
                $$.target = $3;
                $$.opts = optlist_empty();
        }
        | ID '=' lval '(' csv_items ')' {
                $$.kind = $1;
                $$.target = $3;
                $$.opts = $5;
        }
        | ID '=' '(' csv_items ')' {
                $$.kind = $1;
                $$.target = NULL;
                $$.opts = $4;
        }
        ;

opt_csv_tail
        : %empty         { $$ = optlist_empty(); }
        | ',' csv_items  { $$ = $2; }
        ;

csv_items
        : csv_item {
                $$ = optlist_push(optlist_empty(), $1);
        }
        | csv_items ',' csv_item {
                $$ = optlist_push($1, $3);
        }
        ;

csv_item
        : ID '=' expr {
                $$.key = $1;
                $$.val = $3;
        }
        | expr {
                $$.key = NULL;
                $$.val = $1;
        }
        ;

opt_list
        : %empty        { $$ = optlist_empty(); }
        | opt_list opt  { $$ = optlist_push($1, $2); }
        ;

opt
        : ID '=' expr {
                $$.key = $1;
                $$.val = $3;
        }
        | ID {
                $$.key = NULL;
                $$.val = make_expr($1, 0, 1);
        }
        ;

lval
        : ID {
                $$ = $1;
        }
        | lval '.' ID {
                $$ = xasprintf("%s.%s", $1, $3);
                free($1); free($3);
        }
        | lval ARROW ID {
                $$ = xasprintf("%s->%s", $1, $3);
                free($1); free($3);
        }
        | lval '[' expr ']' {
                $$ = xasprintf("%s[%s]", $1, $3.text);
                free($1); free_expr($3);
        }
        ;

primary_expr
        : ID            { $$ = make_expr($1, 0, 1); }
        | INT           { $$ = make_expr($1, 0, 0); }
        | STRING        { $$ = make_expr($1, 1, 0); }
        | '(' expr ')'  { $$ = make_expr(xasprintf("(%s)", $2.text), 0, 0); free_expr($2); }
        ;

expr_csv
        : expr {
                $$ = $1.text;
        }
        | expr_csv ',' expr {
                $$ = xasprintf("%s, %s", $1, $3.text);
                free($1); free_expr($3);
        }
        ;

postfix_expr
        : primary_expr
        | postfix_expr '(' ')' {
                $$ = make_expr(xasprintf("%s()", $1.text), 0, 0);
                free_expr($1);
        }
        | postfix_expr '(' expr_csv ')' {
                $$ = make_expr(xasprintf("%s(%s)", $1.text, $3), 0, 0);
                free_expr($1); free($3);
        }
        | postfix_expr '[' expr ']' {
                $$ = make_expr(xasprintf("%s[%s]", $1.text, $3.text), 0, 1);
                free_expr($1); free_expr($3);
        }
        | postfix_expr '.' ID {
                $$ = make_expr(xasprintf("%s.%s", $1.text, $3), 0, 1);
                free_expr($1); free($3);
        }
        | postfix_expr ARROW ID {
                $$ = make_expr(xasprintf("%s->%s", $1.text, $3), 0, 1);
                free_expr($1); free($3);
        }
        | postfix_expr SCOPE ID {
                $$ = make_expr(xasprintf("%s::%s", $1.text, $3), 0, 1);
                free_expr($1); free($3);
        }
        ;

unary_expr
        : postfix_expr
        | '-' unary_expr { $$ = make_expr(xasprintf("-%s", $2.text), 0, 0); free_expr($2); }
        | '+' unary_expr { $$ = make_expr(xasprintf("+%s", $2.text), 0, 0); free_expr($2); }
        | '&' unary_expr { $$ = make_expr(xasprintf("&%s", $2.text), 0, 0); free_expr($2); }
        | '*' unary_expr { $$ = make_expr(xasprintf("*%s", $2.text), 0, 1); free_expr($2); }
        ;

mul_expr
        : unary_expr
        | mul_expr '*' unary_expr { $$ = make_expr(xasprintf("%s * %s", $1.text, $3.text), 0, 0); free_expr($1); free_expr($3); }
        | mul_expr '/' unary_expr { $$ = make_expr(xasprintf("%s / %s", $1.text, $3.text), 0, 0); free_expr($1); free_expr($3); }
        | mul_expr '%' unary_expr { $$ = make_expr(xasprintf("%s %% %s", $1.text, $3.text), 0, 0); free_expr($1); free_expr($3); }
        ;

add_expr
        : mul_expr
        | add_expr '+' mul_expr { $$ = make_expr(xasprintf("%s + %s", $1.text, $3.text), 0, 0); free_expr($1); free_expr($3); }
        | add_expr '-' mul_expr { $$ = make_expr(xasprintf("%s - %s", $1.text, $3.text), 0, 0); free_expr($1); free_expr($3); }
        ;

expr
        : add_expr
        ;

%%

/* Starts a new output line, indented like the directive being expanded. */
static void
emit(const char *fmt, ...)
{
        va_list ap;
        fprintf(yyout, "\n%s", directive_indent);
        va_start(ap, fmt);
        vfprintf(yyout, fmt, ap);
        va_end(ap);
}

void
yyerror(const char *msg)
{
        fprintf(stderr, "%s:%d: %s\n", input_name, directive_lineno, msg);
}
