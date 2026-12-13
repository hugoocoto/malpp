#include <cstdio>
#include <cstdlib>

int
main()
{
        // mal: init

        const long rows = 4, cols = 6;
        const long total = rows * cols;
        long *grid = nullptr;

        // mal: single
        grid = (long *) std::calloc((size_t) total, sizeof(long));

        long i = 0, j = 0, best = 0;
        // mal: loop i->rows, j->cols vec=grid(total, result=0) acc=best(op=max, result=0)
        for (; i < rows; i++) {
                for (; j < cols; j++) {
                        long v = i * 10 + j;
                        grid[i * cols + j] = v;
                        if (v > best) best = v;
                        // mal: check
                }
                j = 0;
        }

        // Small 2x2 ND loop (4 iters < max procs) with explicit non-zero starts
        long a = 1, b = 1, sub_sum = 0;
        // mal: loop a=1->3, b=1->3
        // mal: acc sub_sum
        for (; a < 3; a++) {
                for (; b < 3; b++) {
                        sub_sum += a * 10 + b;
                        // mal: check
                }
                b = 1;
        }

        // mal: finalize

        // mal: single
        {
                int ok = 1;
                for (long r = 0; r < rows; r++)
                        for (long c = 0; c < cols; c++)
                                if (grid[r * cols + c] != r * 10 + c)
                                        ok = 0;
                std::printf("nd=%s best=%ld sub=%ld\n", ok ? "OK" : "WRONG", best, sub_sum);
                std::free(grid);
        }

        return 0;
}
