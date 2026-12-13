#ifndef MALPP_SHARED_H
#define MALPP_SHARED_H

#define VMAJ 0
#define VMIN 2
#define VPAT 0

/* Set by the lexer when it finds a directive, used by the parser to expand it. */
extern char directive_indent[64];
extern int directive_lineno;

/* Input file name, for error messages. */
extern const char *input_name;

/* Closes a pending auto-init loop header before the following user statement. */
void flush_auto_loop_close(const char *next_indent);

#endif
