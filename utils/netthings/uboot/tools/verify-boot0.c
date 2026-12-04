/*
 * verify-boot0: decode an Allwinner boot0 NAND image (raw page+OOB stream)
 * the way the A23 BROM is believed to read it, and check every copy.
 *
 * Format (verified against the factory boot0 of the NetThings tablet):
 * page+OOB records (8192+744 by default; -p and -o give other sizes, for
 * example -p 4096 -o 224), one copy every 64 pages, 1024 payload bytes per page,
 * per page: 1024 data + 4 user bytes + 112 BCH bytes (t=64, m=14,
 * poly 0x5803), the 1140 bytes scrambled with the fixed seed 0x4a80.
 *
 * Usage: verify-boot0 [-p PAGE] [-o OOB] <raw-stream> [expected-spl.bin]
 * Exit status 0 only if every copy that is present decodes, has a good
 * eGON checksum and (if given) matches expected-spl.bin byte for byte.
 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <stdint.h>
#include <linux/bch.h>

static long P = 8192, O = 744, PG = 8192 + 744;
#define USABLE 1024
#define ECCB 112
#define COPY_STRIDE 64

static uint16_t lfsr(uint16_t s, int n)
{
	s &= 0x7fff;
	while (n--)
		s = ((s >> 1) | ((((s >> 0) ^ (s >> 1)) & 1) << 14)) & 0x7fff;
	return s;
}

static void scr(uint8_t *d, int n)
{
	uint16_t s = lfsr(0x4a80, 15);

	for (int i = 0; i < n; i++) {
		d[i] ^= s;
		s = lfsr(s, 8);
	}
}

static void swp(uint8_t *b, int n)
{
	for (int j = 0; j < n; j++) {
		uint8_t x = b[j], y = 0;

		for (int i = 0; i < 8; i++)
			if (x & (1 << i))
				y |= 1 << (7 - i);
		b[j] = y;
	}
}

static int all_ff(const uint8_t *p, long n)
{
	for (long i = 0; i < n; i++)
		if (p[i] != 0xff)
			return 0;
	return 1;
}

/* Decode one page into out[1024]. Returns bit flips, or -1 if uncorrectable. */
static int decode_page(struct bch_control *b, const uint8_t *raw, uint8_t *out)
{
	uint8_t pg[USABLE + 4 + ECCB], d[USABLE + 4], e[ECCB];
	unsigned int errloc[64];
	int k;

	memcpy(pg, raw, sizeof(pg));
	scr(pg, sizeof(pg));
	memcpy(d, pg, USABLE + 4);
	memcpy(e, pg + USABLE + 4, ECCB);
	swp(d, USABLE + 4);
	swp(e, ECCB);
	k = decode_bch(b, d, USABLE + 4, e, NULL, NULL, errloc);
	if (k < 0)
		return -1;
	for (int i = 0; i < k; i++)
		if (errloc[i] < (USABLE + 4) * 8)
			d[errloc[i] / 8] ^= 1 << (errloc[i] % 8);
	swp(d, USABLE + 4);
	memcpy(out, d, USABLE);
	return k;
}

int main(int argc, char **argv)
{
	FILE *f;
	long n, npages;
	uint8_t *raw, *exp = NULL;
	long explen = 0;
	int fail = 0, ncopies = 0;
	struct bch_control *b;

	while (argc > 2 && argv[1][0] == '-' && (argv[1][1] == 'p' || argv[1][1] == 'o') && !argv[1][2]) {
		long v = strtol(argv[2], NULL, 0);

		if (argv[1][1] == 'p')
			P = v;
		else
			O = v;
		argv += 2;
		argc -= 2;
	}
	PG = P + O;
	if (argc < 2 || P < 2048 || O < 4 + ECCB) {
		fprintf(stderr, "usage: %s [-p PAGE] [-o OOB] raw-stream [expected-spl.bin]\n", argv[0]);
		return 2;
	}
	f = fopen(argv[1], "rb");
	if (!f) {
		perror(argv[1]);
		return 2;
	}
	fseek(f, 0, SEEK_END);
	n = ftell(f);
	rewind(f);
	raw = malloc(n);
	if (fread(raw, 1, n, f) != (size_t)n)
		return 2;
	fclose(f);
	if (n % PG) {
		fprintf(stderr, "size %ld is not a multiple of %ld\n", n, PG);
		return 2;
	}
	npages = n / PG;
	if (argc > 2) {
		f = fopen(argv[2], "rb");
		if (!f) {
			perror(argv[2]);
			return 2;
		}
		fseek(f, 0, SEEK_END);
		explen = ftell(f);
		rewind(f);
		exp = malloc(explen);
		if (fread(exp, 1, explen, f) != (size_t)explen)
			return 2;
		fclose(f);
	}

	b = init_bch(14, 64, 0x5803);
	if (!b) {
		fprintf(stderr, "init_bch failed\n");
		return 2;
	}

	printf("%ld pages (%ld blocks of 256)\n", npages, npages / 256);
	for (long c = 0; c * COPY_STRIDE < npages; c++) {
		long p0 = c * COPY_STRIDE;
		uint8_t first[USABLE], *img;
		uint32_t len, cs, s = 0;
		int k, maxf = 0, tot = 0, bad = 0, erased = 0, bbm_bad = 0;
		long npg, tail_dirty = 0;

		if (all_ff(raw + p0 * PG, PG)) {
			printf("copy %ld (page %3ld): empty\n", c, p0);
			continue;
		}
		ncopies++;
		k = decode_page(b, raw + p0 * PG, first);
		if (k < 0 || memcmp(first + 4, "eGON.BT0", 8)) {
			printf("copy %ld (page %3ld): FAIL: no eGON.BT0 header (bch %d)\n", c, p0, k);
			fail = 1;
			continue;
		}
		len = first[16] | first[17] << 8 | first[18] << 16 | (uint32_t)first[19] << 24;
		npg = (len + USABLE - 1) / USABLE;
		if (len < 32 || npg > COPY_STRIDE) {
			printf("copy %ld: FAIL: bad length %u\n", c, len);
			fail = 1;
			continue;
		}
		img = calloc(npg, USABLE);
		for (long p = 0; p < npg; p++) {
			const uint8_t *rp = raw + (p0 + p) * PG;

			if (all_ff(rp, PG)) {
				/* builder leaves pages with all-0xff payload unwritten */
				erased++;
				memset(img + p * USABLE, 0xff, USABLE);
				continue;
			}
			if (rp[P] != 0xff || rp[P + 1] != 0xff)
				bbm_bad++;
			k = decode_page(b, rp, img + p * USABLE);
			if (k < 0) {
				bad++;
				continue;
			}
			tot += k;
			if (k > maxf)
				maxf = k;
		}
		for (long p = p0 + npg; p < p0 + COPY_STRIDE && p < npages; p++)
			if (!all_ff(raw + p * PG, PG))
				tail_dirty++;
		cs = img[12] | img[13] << 8 | img[14] << 16 | (uint32_t)img[15] << 24;
		memcpy(img + 12, "\x39\x6c\x0a\x5f", 4); /* 0x5F0A6C39 stamp, LE */
		for (uint32_t i = 0; i < len; i += 4)
			s += img[i] | img[i + 1] << 8 | img[i + 2] << 16 | (uint32_t)img[i + 3] << 24;
		img[12] = cs;
		img[13] = cs >> 8;
		img[14] = cs >> 16;
		img[15] = cs >> 24;
		printf("copy %ld (page %3ld): len %u (%ld pages) flips %d max/page %d uncorrectable %d erased-pages %d bbm!=ff %d dirty-tail %ld checksum %s",
		       c, p0, len, npg, tot, maxf, bad, erased, bbm_bad, tail_dirty, cs == s ? "OK" : "BAD");
		if (cs != s || bad || bbm_bad)
			fail = 1;
		if (exp) {
			int same = explen >= (long)len && !memcmp(img, exp, len);

			printf(" matches-spl %s", same ? "yes" : "NO");
			if (!same)
				fail = 1;
		}
		printf("\n");
		free(img);
	}
	if (!ncopies) {
		printf("FAIL: no copies found\n");
		fail = 1;
	}
	printf("%s: %d copies\n", fail ? "FAIL" : "PASS", ncopies);
	return fail;
}
