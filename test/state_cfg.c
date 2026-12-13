#include <climits>
#include <cstdio>

#ifdef MALPP
static int g_state = 7;

static ResizeDecision
keep_size(const EpochMetrics &m)
{
        (void) m;
        return ResizeDecision {};
}

static ResizeStateBlob
save_state()
{
        return ResizeStateBlob { &g_state, sizeof(g_state) };
}

static void
load_state(const void *data, size_t len)
{
        if (data && len == sizeof(g_state))
                g_state = *(const int *) data;
}
#endif

int
main()
{
        // mal: decide=keep_size
        // mal: state=save_state,load_state
        // mal: init custom
        // mal: resize=on
        // mal: min_horizon=1

        long i = 0, lim = 6;
        long prod_v = 1;
        long min_v = LONG_MAX;

        // mal: loop i->lim
        // mal: acc prod_v op=prod result=0
        // mal: acc min_v op=min result=0
        for (; i < lim; i++) {
                prod_v *= (i + 1);
                if (10 + i < min_v) min_v = 10 + i;
                // mal: check
        }

        // mal: finalize

        // mal: single
        std::printf("prod=%ld min=%ld\n", prod_v, min_v);

        return 0;
}
