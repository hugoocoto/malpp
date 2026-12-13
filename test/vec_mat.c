#include <cmath>
#include <cstdio>
#include <cstdlib>

int
main()
{
        // mal: init auto

        const long M = 24, K = 8, N = 6;
        float *A = nullptr, *B = nullptr, *C = nullptr;

        // mal: single
        {
                A = (float *) std::malloc((size_t) (M * K) * sizeof(float));
                B = (float *) std::malloc((size_t) (K * N) * sizeof(float));
                C = (float *) std::malloc((size_t) (M * N) * sizeof(float));
                for (long r = 0; r < M; r++)
                        for (long c = 0; c < K; c++)
                                A[r * K + c] = (float) (r + 1);
                for (long k = 0; k < K * N; k++)
                        B[k] = 1.0f;
        }

        long i = 0, lim = M;
        // mal: loop i->lim
        // mal: mat A(M, K)
        // mal: mat B(K, N) shared_all ro
        // mal: mat C(M, N) result=0
        for (; i < lim; i++) {
                for (long j = 0; j < N; j++) {
                        float acc = 0.0f;
                        for (long k = 0; k < K; k++)
                                acc += A[i * K + k] * B[k * N + j];
                        C[i * N + j] = acc;
                }
                // mal: check
        }

        float *out = nullptr;
        // mal: single
        out = (float *) std::malloc((size_t) M * sizeof(float));

        long r = 0, rlim = M;
        // mal: loop r->rlim vec=out(M, result=0)
        for (; r < rlim; r++) {
                out[r] = (float) (r * 2);
                // mal: check
        }

        // mal: finalize

        // mal: single
        {
                int ok = 1;
                for (long row = 0; row < M; row++) {
                        float exp = (float) (row + 1) * (float) K;
                        for (long col = 0; col < N; col++)
                                if (std::fabs(C[row * N + col] - exp) > 1e-4f)
                                        ok = 0;
                        if (std::fabs(out[row] - (float) (row * 2)) > 1e-4f)
                                ok = 0;
                }
                std::printf("vec_mat=%s\n", ok ? "OK" : "WRONG");
                std::free(C);
                std::free(out);
        }
        std::free(B);

        return 0;
}
