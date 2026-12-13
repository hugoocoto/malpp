#include <cstdio>
#include <cstdlib>

int
main()
{
        const long N = 20;
        long *arr = (long *) std::calloc((size_t) N, sizeof(long));
        long i = 0, lim = N, total = 0;

        // mal: loop i->lim
        // mal: vec arr(N) result=0
        // mal: acc total
        for (; i < lim; i++) {
                arr[i] = i * 3;
                total += arr[i];
                // mal: check
        }

        // mal: single
        {
                int ok = (total == 570);
                for (long k = 0; k < N; k++)
                        if (arr[k] != k * 3) ok = 0;
                std::printf("auto_attach=%s\n", ok ? "OK" : "WRONG");
        }
        std::free(arr);

        return 0;
}
