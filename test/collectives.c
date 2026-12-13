#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <vector>

int
main()
{
        // mal: init policy=cost
        // mal: resize=off
        // mal: min_horizon=0

        long M = 0;
        int weights[3] = { 0, 0, 0 };

        // mal: single
        {
                M = 40;
                weights[0] = 2;
                weights[1] = 3;
                weights[2] = 5;
        }

        // mal: bcast M
        // mal: bcast weights, 3 root=0

        const int wsum = weights[0] + weights[1] + weights[2];
        double sum_sq = 0.0;
        long i1 = 0, lim1 = M;

        // mal: loop i1->lim1 acc=sum_sq
        for (; i1 < lim1; i1++) {
                double v = (double) (i1 + 1);
                sum_sq += v * v;
                // mal: check
        }
        // mal: sync sum_sq

        const double norm = std::sqrt(sum_sq);

        double mx[2] = { 0.0, 0.0 };
        long i2 = 0, lim2 = M;
        // mal: loop i2->lim2
        for (; i2 < lim2; i2++) {
                double a = (double) (i2 + 1);
                double b = (double) (M - i2) * 2.0;
                if (a > mx[0]) mx[0] = a;
                if (b > mx[1]) mx[1] = b;
                // mal: check
        }
        // mal: sync mx, 2 op=max

        // mal: finalize

        // mal: rank=0
        {
                double ref_sq = 0.0;
                for (long k = 1; k <= M; k++) ref_sq += (double) (k * k);
                int ok = (wsum == 10)
                      && (std::fabs(norm - std::sqrt(ref_sq)) < 1e-6)
                      && (std::fabs(mx[0] - 40.0) < 1e-9)
                      && (std::fabs(mx[1] - 80.0) < 1e-9);
                std::printf("collectives=%s\n", ok ? "OK" : "WRONG");
        }

        return 0;
}
