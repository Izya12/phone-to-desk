/* raw10topnm - convert a packed RAW10 frame from the OnePlus 7 IMX586 into PPM.
 *
 * The libcamera simple pipeline delivers 4000x3000 RAW10 with a 5008-byte row
 * stride (5000 packed bytes + 8 padding). This tool unpacks the 10-bit samples,
 * does a half-resolution RGGB demosaic and writes binary P6 PPM, which
 * ImageMagick can turn into JPEG.
 */
#include <stdio.h>
#include <stdint.h>
#include <stdlib.h>

#define W 4000
#define H 3000
#define STRIDE 5008
#define PACKED 5000

int main(int argc, char **argv)
{
	if (argc != 3) {
		fprintf(stderr, "usage: %s input.raw output.ppm\n", argv[0]);
		return 1;
	}

	FILE *in = fopen(argv[1], "rb");
	if (!in) {
		perror(argv[1]);
		return 1;
	}

	size_t rowbytes = STRIDE;
	uint8_t *row = malloc(rowbytes);
	uint16_t *img = malloc((size_t)W * H * sizeof(uint16_t));
	if (!row || !img) {
		fprintf(stderr, "out of memory\n");
		return 1;
	}

	for (int y = 0; y < H; y++) {
		if (fread(row, 1, rowbytes, in) != rowbytes) {
			fprintf(stderr, "short read at row %d\n", y);
			return 1;
		}
		uint16_t *dst = img + (size_t)y * W;
		for (int g = 0; g < PACKED / 5; g++) {
			const uint8_t *b = row + g * 5;
			dst[g * 4 + 0] = b[0] | ((b[4] & 0x03) << 8);
			dst[g * 4 + 1] = b[1] | (((b[4] >> 2) & 0x03) << 8);
			dst[g * 4 + 2] = b[2] | (((b[4] >> 4) & 0x03) << 8);
			dst[g * 4 + 3] = b[3] | (((b[4] >> 6) & 0x03) << 8);
		}
	}
	fclose(in);

	FILE *out = fopen(argv[2], "wb");
	if (!out) {
		perror(argv[2]);
		return 1;
	}
	fprintf(out, "P6\n%d %d\n255\n", W / 2, H / 2);
	for (int y = 0; y < H; y += 2) {
		for (int x = 0; x < W; x += 2) {
			/* RGGB: (0,0)=R (0,1)=G (1,0)=G (1,1)=B */
			uint16_t r = img[(size_t)y * W + x];
			uint16_t g1 = img[(size_t)y * W + x + 1];
			uint16_t g2 = img[(size_t)(y + 1) * W + x];
			uint16_t b = img[(size_t)(y + 1) * W + x + 1];
			uint8_t px[3];
			px[0] = (uint8_t)(r >> 2);
			px[1] = (uint8_t)(((g1 + g2) >> 1) >> 2);
			px[2] = (uint8_t)(b >> 2);
			fwrite(px, 1, 3, out);
		}
	}
	fclose(out);
	return 0;
}
