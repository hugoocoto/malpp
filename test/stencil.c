#include <algorithm>
#include <cmath>
#include <cstdio>
#include <vector>

int
main()
{
        // mal: init

        const long D = 256;
        const long T = 40;
        const double alpha = 0.25;

        std::vector<double> u((size_t) D), un((size_t) D);
        double sum0 = 0.0;
        for (long g = 0; g < D; g++) {
                u[(size_t) g] = 1.0 + std::sin(6.2831853 * (double) g / (double) D);
                sum0 += u[(size_t) g];
        }
        un = u;

        for (long t = 0; t < T; t++) {
                long i = 0, lim = D;
                // mal: horizon T - t
                // mal: loop i->lim
                for (; i < lim; i++) {
                        const long im = (i == 0) ? D - 1 : i - 1;
                        const long ip = (i == D - 1) ? 0 : i + 1;
                        un[(size_t) i] = u[(size_t) i] + alpha * (u[(size_t) im] - 2.0 * u[(size_t) i] + u[(size_t) ip]);
                }
                // mal: step un.data(), D
                u.swap(un);
        }

        // mal: finalize

        // mal: single
        {
                double sum = 0.0;
                for (long g = 0; g < D; g++) sum += u[(size_t) g];
                double drift = std::fabs(sum - sum0) / std::max(1.0, std::fabs(sum0));
                std::printf("stencil=%s\n", drift < 1e-6 ? "OK" : "WRONG");
        }

        return 0;
}
