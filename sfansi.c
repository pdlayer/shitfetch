#include "sfansi.h"

#include <stdbool.h>
#include <stddef.h>
#include <string.h>

static bool
append_all(char *dst, size_t *len, size_t limit, const char *src, size_t n)
{
	if (*len + n > limit)
		return false;
	memcpy(dst + *len, src, n);
	*len += n;
	dst[*len] = '\0';
	return true;
}

static bool
append_sgr(char *dst, size_t *len, size_t limit, const char *code)
{
	size_t code_len = strlen(code);

	if (*len + 2 + code_len + 1 > limit)
		return false;
	dst[(*len)++] = '\033';
	dst[(*len)++] = '[';
	memcpy(dst + *len, code, code_len);
	*len += code_len;
	dst[(*len)++] = 'm';
	dst[*len] = '\0';
	return true;
}

static size_t
utf8_seq_len(const char *s)
{
	unsigned char c = (unsigned char)s[0];
	size_t len;
	size_t i;

	if ((c & 0xE0u) == 0xC0u)
		len = 2;
	else if ((c & 0xF0u) == 0xE0u)
		len = 3;
	else if ((c & 0xF8u) == 0xF0u)
		len = 4;
	else
		return 1;
	for (i = 1; i < len; i++) {
		if (((unsigned char)s[i] & 0xC0u) != 0x80u)
			return i;
	}
	return len;
}

void
sfansi_parse_logo_line(const char *input, const char *palette[9],
	char *output, size_t output_cap, size_t *visible_len)
{
	const char *p = input;
	const char esc = '\033';
	const char reset[] = "\033[0m";
	size_t reset_len = sizeof(reset) - 1;
	size_t len = 0;
	size_t limit;
	size_t seq;

	if (output_cap == 0)
		return;
	output[0] = '\0';
	if (visible_len != NULL)
		*visible_len = 0;

	/* Reserve room for the trailing reset sequence so it is never truncated. */
	limit = output_cap - 1 > reset_len ? output_cap - 1 - reset_len : 0;
	append_sgr(output, &len, limit, palette[0]);

	while (*p != '\0') {
		if (*p == '\n' || *p == '\r') {
			p++;
			continue;
		}

		if (*p == esc) {
			const char *start = p;
			p++;
			if (*p == '[') {
				p++;
				while (*p != '\0' && *p != '\n') {
					unsigned char ch = (unsigned char)*p;
					p++;
					if (ch >= 0x40 && ch <= 0x7E)
						break;
				}
				append_all(output, &len, limit, start, (size_t)(p - start));
				continue;
			}
			continue;
		}

		if (*p == '$') {
			char n = *(p + 1);

			if (n == '$') {
				if (append_all(output, &len, limit, "$", 1) && visible_len != NULL)
					(*visible_len)++;
				p += 2;
				continue;
			}
			if (n >= '1' && n <= '9') {
				int idx = n - '1';

				append_sgr(output, &len, limit, palette[idx]);
				p += 2;
				continue;
			}
		}

		seq = utf8_seq_len(p);
		if (append_all(output, &len, limit, p, seq) && visible_len != NULL)
			(*visible_len)++;
		p += seq;
	}

	if (len + reset_len <= output_cap - 1) {
		memcpy(output + len, reset, reset_len);
		len += reset_len;
		output[len] = '\0';
	}
}
