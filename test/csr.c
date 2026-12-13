#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <vector>

int
main()
{
        // mal: init

        long M = 0, nnz = 0;
        // mal: single
        {
                M = 32;
                nnz = M * 2;
        }
        // mal: bcast M
        // mal: bcast nnz

        std::vector<long> row_ptr((size_t) M + 1, 0);
        float *val = nullptr;
        int *col = nullptr;
        float *y = nullptr;

        // mal: single
        {
                val = (float *) std::malloc((size_t) nnz * sizeof(float));
                col = (int *) std::malloc((size_t) nnz * sizeof(int));
                y = (float *) std::calloc((size_t) M, sizeof(float));
                for (long r = 0; r < M; r++) {
                        row_ptr[(size_t) r] = r * 2;
                        col[r * 2] = (int) r;
                        val[r * 2] = 2.0f;
                        col[r * 2 + 1] = (int) ((r + 1) % M);
                        val[r * 2 + 1] = 1.0f;
                }
                row_ptr[(size_t) M] = nnz;
        }

        std::vector<float> x((size_t) M);
        for (long c = 0; c < M; c++) x[(size_t) c] = (float) (c + 1);

        long row = 0, lim = M;
        // mal: loop row->lim
        // mal: csr val, col, row_ptr.data(), M, nnz
        // mal: vec y(M) result=0
        for (; row < lim; row++) {
                float acc = 0.0f;
                for (long k = row_ptr[(size_t) row]; k < row_ptr[(size_t) row + 1]; k++)
                        acc += val[k] * x[(size_t) col[k]];
                y[row] = acc;
                // mal: check
        }

        // mal: finalize

        // mal: single
        {
                int ok = 1;
                for (long r = 0; r < M; r++) {
                        float exp = 2.0f * (float) (r + 1) + (float) (((r + 1) % M) + 1);
                        if (std::fabs(y[r] - exp) > 1e-4f) ok = 0;
                }
                std::printf("csr=%s\n", ok ? "OK" : "WRONG");
                std::free(y);
        }

        return 0;
}
