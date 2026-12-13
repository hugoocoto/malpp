# malpp: preproc abstraction layer for libmalleable

The aim of this tool is to give programmers the ability to enable malleability
just by adding comments to their loops and runtime boundaries, while keeping
the original source compilable as plain sequential C/C++.

# Usage

## Build

malpp is a flex + bison program. Building it needs flex, bison and a C
compiler:

```sh
make        # builds malpp
make test   # runs the tests (uses MALLEABLE_DIR if set, otherwise clones MMP.git)
```

## Command usage

malpp reads the file given as argument (or stdin) and writes the expanded
source to stdout, so it can be embedded into any build pipeline:

```sh
malpp program.c > program_malleable.cpp
```

The parsing can be done automatically from the Makefile with a rule like the one
below:

```make
program_malleable.cpp: program.c
	malpp $^ > $@
```

## Example

With malpp, a malleable sum of squares only needs the directives:

```c
long i = 0, iters = 10, sum = 0;

// mal: loop i->iters acc=sum
for (; i < iters; i++) {
    sum += i * i;
    // mal: check
}

// mal: single
printf("sum=%ld\n", sum);
```

Without malpp, same problem:

```cpp
mal_init();

const long total = 10;
long i, limit, sum = 0;
MalFor f = mal_for(total, &i, &limit);
mal_attach_acc(f, &sum);

for (; i < limit; i++) {
    sum += i * i;
    mal_check_for(f);
}

mal_finalize();

if (mal_rank() == 0)
    printf("sum=%ld\n", sum);
```

## Directives

Directive names and option keywords are case-insensitive; C/C++ identifiers
preserve their original case.

### Lifecycle: `mal: init` and `mal: finalize`

For programs with a single loop, `// mal: init` and `// mal: finalize` are
optional: `// mal: loop` automatically wraps the loop in `mal_init()` and
`mal_finalize()`.

For programs with multiple loops, iterative kernels (`horizon` + `step`), or
directives before the first loop (`single`, `bcast`, `resize`), declare the
runtime lifecycle explicitly:

```c
// mal: init
// mal: init auto
// mal: init policy=cost
...
// mal: finalize
```

Supported built-in policies: `auto`, `throughput`, `efficiency` (or `energy`),
`fixed` (or `fixed_sequence`), `cost`, `custom`.

### Runtime configuration: `mal: resize` and `mal: min_horizon`

```c
// mal: resize=off
// mal: resize=on
// mal: min_horizon=0
```

Expands to `mal_set_resize_enabled(...)` and
`mal_set_resize_min_horizon_epochs(...)`.

### Resize decisions & state: `mal: decide`, `mal: state`, `mal: state_plugin`

`// mal: decide=<func>` registers a C++ decision function (`mal_set_decide_resize_func`).
Guard function definitions with `#ifdef MALPP` so the plain build still compiles:

```c
#ifdef MALPP
static ResizeDecision
keep_size(const EpochMetrics &m)
{
        (void) m;
        return ResizeDecision {};
}
#endif

// mal: decide=keep_size
```

`// mal: decide=<path>:<func>` loads a decision symbol from a shared library
(`mal_set_decide_resize_plugin`):

```c
// mal: decide="./decide.so":"decide"
// mal: decide=so:fn
```

Register decision state save/load callbacks with `// mal: state`:

```c
// mal: state=my_save,my_load             // mal_set_decide_resize_state_funcs
// mal: state="save","load"               // mal_set_decide_resize_state_plugin
// mal: state_plugin=save_sym,load_sym    // mal_set_decide_resize_state_plugin (const char* vars)
```

### Malleable loops: `mal: loop` and `mal: check`

#### 1D loop

```c
long i = 0, iters = 100;

// mal: loop i->iters
for (; i < iters; i++) {
    // mal: check
}
```

`i` and `iters` must be modifiable `long` variables declared outside the loop,
with `i` initialized to `0`. `// mal: check` expands to `mal_check_for(...)`
and must appear at the end of the loop body.

#### Collapsed N-D nested loops

Pass comma-separated dimensions to collapse nested loops via
`mal_for_nd_begin()`:

```c
long i = 0, j = 0;

// mal: loop i->rows, j->cols
for (; i < rows; i++) {
    for (; j < cols; j++) {
        // mal: check
    }
    j = 0;
}
```

An explicit start value can be given per dimension (`i=s0->rows, j=s1->cols`);
when omitted, each dimension starts from the iterator's current value.

### Iterative / stencil kernels: `mal: horizon` and `mal: step`

```c
// mal: init
for (long t = 0; t < T; t++) {
    long i = 0, lim = D;
    // mal: horizon T - t
    // mal: loop i->lim
    for (; i < lim; i++) {
        ...
    }
    // mal: step un.data(), D
    u.swap(un);
}
// mal: finalize
```

`// mal: step <buf>, <total_n> [elem=<size>]` defaults `elem` to `sizeof(*(<buf>))`.

### Data attachment: `acc`, `vec`, `mat`, `csr`

Attachments can be written either as standalone directives immediately after
`// mal: loop` or inline on the `// mal: loop` line:

#### Accumulators (`mal_attach_acc`)

```c
// mal: loop i->N acc=sum
// mal: loop i->N acc=best(op=max, result=0)

// Standalone:
// mal: acc sum
// mal: acc best op=max result=0
```

Supported ops: `sum` (default), `prod`, `min`, `max` (or any `MPI_*` op).

#### Vectors (`mal_attach_vec`)

```c
// mal: loop i->N vec=A(N) vec=C(N, result=0)

// Standalone:
// mal: vec A(N)
// mal: vec B(N) shared_all ro
// mal: vec C(N) result=0
```

Options (order-independent, key=value or bare flag):
- `result=<rank>` (default `-1`)
- `policy=` or bare: `partitioned` (default), `shared_active`, `shared_all`
- `exec=` or bare: `inherit` (default), `sync`, `async`
- `access=` or bare: `rw`/`read_write` (default), `ro`/`read_only`
- `elem=<bytes>` (default `sizeof(*(<ptr>))`)

#### Matrices (`mal_attach_mat`)

```c
// mal: loop i->M
// mal: mat A(M, K)
// mal: mat B(K, N) shared_all ro
// mal: mat C(M, N) result=0

// Inline:
// mal: loop i->M mat=A(M, K) mat=B(K, N, shared_all, ro) mat=C(M, N, result=0)
```

Accepts the same options as `vec`.

#### CSR sparse matrices (`mal_attach_csr`)

```c
// mal: loop row->M
// mal: csr val, col, row_ptr.data(), M, nnz
// mal: vec y(M) result=0

// Inline:
// mal: loop row->M csr=(val, col, row_ptr.data(), M, nnz) vec=y(M, result=0)
```

### Collectives: `mal: sync` and `mal: bcast`

```c
// mal: sync sum_sq                    // mal_sync(f, &sum_sq, 1)
// mal: sync best op=max               // mal_sync(f, &best, 1, MPI_MAX)
// mal: sync buf, count op=max         // mal_sync(f, buf, (int)(count), MPI_MAX)

// mal: bcast M                        // mal_bcast(M)
// mal: bcast M root=0                 // mal_bcast(M, 0)
// mal: bcast buf, count root=0        // mal_bcast(buf, (int)(count), 0)
```

### Rank guards: `mal: single` and `mal: rank`

```c
// mal: single
printf("done\n");

// mal: single=0
// mal: rank=r
```

Expands to `if (mal_rank() == 0)` or `if (mal_rank() == (<expr>))`.

# Optimization

In auto-init mode (single loop without explicit `// mal: init`), generated code
uses a `malpp_i`-style dispatch loop purely as a structural template; it
produces correct output even unoptimized, but at `-O0` you pay for a real loop
and branches that only exist to be folded away. Build with `-O1` or higher to
let the compiler eliminate this scaffolding (or use explicit `// mal: init` /
`// mal: finalize`, which emits no dispatch loop).

# Collaboration

I'm open to any kind of collaboration. I only ask collaborators to review the
code 'by hand' and test it properly before creating a pull request.
