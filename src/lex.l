%option noinput nounput noyywrap yylineno case-insensitive

%{
#include <ctype.h>
#include <string.h>
#include <strings.h>

#include "parse.h"
#include "shared.h"

char directive_indent[64];
int directive_lineno;
static char line_indent[sizeof directive_indent];
static int line_indent_len;

static int
is_attach_directive(const char *p)
{
        const char *start;
        size_t len;

        while (*p == ' ' || *p == '\t') p++;
        start = p;
        if (!(isalpha((unsigned char) *p) || *p == '_')) return 0;
        while (isalnum((unsigned char) *p) || *p == '_') p++;
        len = (size_t) (p - start);
        if (len != 3) return 0;
        return strncasecmp(start, "vec", 3) == 0
            || strncasecmp(start, "mat", 3) == 0
            || strncasecmp(start, "csr", 3) == 0
            || strncasecmp(start, "acc", 3) == 0;
}
%}

PREFIX "mal:"
ID     [[:alpha:]_][[:alnum:]_]*
INT    [0-9]+([uUlL]+)?
STRING \"(\\.|[^\\"\n])*\"
CHAR   '(\\.|[^\\'\n])*'
SP     [ \t]

%x DIR_HEAD DIRECTIVE COMMENT

%%

^{SP}+ {
        line_indent_len = yyleng < (int) sizeof line_indent - 1 ? yyleng : (int) sizeof line_indent - 1;
        memcpy(line_indent, yytext, line_indent_len);
        line_indent[line_indent_len] = '\0';
        ECHO;
}

"//"{SP}*{PREFIX}.* {
        char *colon = strchr(yytext, ':');
        if (!is_attach_directive(colon + 1))
                flush_auto_loop_close(line_indent);
        ECHO;
        yyless(colon + 1 - yytext);
        memcpy(directive_indent, line_indent, line_indent_len);
        directive_indent[line_indent_len] = '\0';
        directive_lineno = yylineno;
        BEGIN(DIR_HEAD);
}

"//".*                  { ECHO; }
"/*"                    { ECHO; BEGIN(COMMENT); }
{STRING}                { flush_auto_loop_close(line_indent); ECHO; }
{CHAR}                  { flush_auto_loop_close(line_indent); ECHO; }
\n                      { line_indent_len = 0; line_indent[0] = '\0'; ECHO; }
[^/"' \t\n]+            { flush_auto_loop_close(line_indent); ECHO; }
{SP}+                   { ECHO; }
.                       { flush_auto_loop_close(line_indent); ECHO; }

<COMMENT>"*/"           { ECHO; BEGIN(INITIAL); }
<COMMENT>\n             { line_indent_len = 0; line_indent[0] = '\0'; ECHO; }
<COMMENT>[^*\n]+|"*"    { ECHO; }

<DIR_HEAD>[ \t\r]+      { ; }
<DIR_HEAD>"init"        { BEGIN(DIRECTIVE); return TOK_INIT; }
<DIR_HEAD>"finalize"    { BEGIN(DIRECTIVE); return TOK_FINALIZE; }
<DIR_HEAD>"decide"      { BEGIN(DIRECTIVE); return TOK_DECIDE; }
<DIR_HEAD>"state"       { BEGIN(DIRECTIVE); return TOK_STATE; }
<DIR_HEAD>"state_plugin" { BEGIN(DIRECTIVE); return TOK_STATE_PLUGIN; }
<DIR_HEAD>"resize"      { BEGIN(DIRECTIVE); return TOK_RESIZE; }
<DIR_HEAD>"min_horizon" { BEGIN(DIRECTIVE); return TOK_MIN_HORIZON; }
<DIR_HEAD>"loop"        { BEGIN(DIRECTIVE); return TOK_LOOP; }
<DIR_HEAD>"check"       { BEGIN(DIRECTIVE); return TOK_CHECK; }
<DIR_HEAD>"horizon"     { BEGIN(DIRECTIVE); return TOK_HORIZON; }
<DIR_HEAD>"step"        { BEGIN(DIRECTIVE); return TOK_STEP; }
<DIR_HEAD>"acc"         { BEGIN(DIRECTIVE); return TOK_ACC; }
<DIR_HEAD>"vec"         { BEGIN(DIRECTIVE); return TOK_VEC; }
<DIR_HEAD>"mat"         { BEGIN(DIRECTIVE); return TOK_MAT; }
<DIR_HEAD>"csr"         { BEGIN(DIRECTIVE); return TOK_CSR; }
<DIR_HEAD>"sync"        { BEGIN(DIRECTIVE); return TOK_SYNC; }
<DIR_HEAD>"bcast"       { BEGIN(DIRECTIVE); return TOK_BCAST; }
<DIR_HEAD>"single"      { BEGIN(DIRECTIVE); return TOK_SINGLE; }
<DIR_HEAD>"rank"        { BEGIN(DIRECTIVE); return TOK_RANK; }
<DIR_HEAD>{ID}          { BEGIN(DIRECTIVE); yylval.str = strdup(yytext); return TOK_ID; }
<DIR_HEAD>\n            { line_indent_len = 0; line_indent[0] = '\0'; BEGIN(INITIAL); return TOK_EOL; }
<DIR_HEAD><<EOF>>       { BEGIN(INITIAL); return TOK_EOL; }
<DIR_HEAD>.             { BEGIN(DIRECTIVE); return yytext[0]; }

<DIRECTIVE>[ \t\r]+     { ; }
<DIRECTIVE>"->"         { return TOK_ARROW; }
<DIRECTIVE>"::"         { return TOK_SCOPE; }
<DIRECTIVE>{INT}        { yylval.str = strdup(yytext); return TOK_INT; }
<DIRECTIVE>{ID}         { yylval.str = strdup(yytext); return TOK_ID; }
<DIRECTIVE>{STRING}     { yylval.str = strdup(yytext); return TOK_STRING; }
<DIRECTIVE>\n           { line_indent_len = 0; line_indent[0] = '\0'; BEGIN(INITIAL); return TOK_EOL; }
<DIRECTIVE><<EOF>>      { BEGIN(INITIAL); return TOK_EOL; }
<DIRECTIVE>.            { return yytext[0]; }

%%
