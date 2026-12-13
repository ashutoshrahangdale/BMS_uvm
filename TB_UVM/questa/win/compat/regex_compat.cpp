/*
 * UVM 1.2 DPI POSIX-regex compatibility shim for Windows toolchains that do
 * not ship regex.h/libregex. The testbench uses POSIX extended expressions;
 * std::regex's extended grammar supplies the required matching behavior.
 */
#include "regex.h"

#include <algorithm>
#include <cstdio>
#include <cstring>
#include <new>
#include <regex>

namespace {

std::regex_constants::syntax_option_type syntax_options(int flags)
{
    std::regex_constants::syntax_option_type options =
        std::regex_constants::extended;
    if (flags & REG_NOSUB)
        options |= std::regex_constants::nosubs;
    if (flags & REG_ICASE)
        options |= std::regex_constants::icase;
    return options;
}

} // namespace

extern "C" int regcomp(regex_t *preg, const char *pattern, int cflags)
{
    if (preg == nullptr || pattern == nullptr)
        return REG_BADPAT;

    preg->implementation = nullptr;
    preg->compile_flags = cflags;
    try {
        preg->implementation = new std::regex(pattern, syntax_options(cflags));
        return 0;
    } catch (const std::bad_alloc &) {
        return REG_ESPACE;
    } catch (const std::regex_error &) {
        return REG_BADPAT;
    } catch (...) {
        return REG_BADPAT;
    }
}

extern "C" int regexec(const regex_t *preg, const char *string, size_t nmatch,
                         regmatch_t pmatch[], int eflags)
{
    if (preg == nullptr || preg->implementation == nullptr || string == nullptr)
        return REG_BADPAT;

    try {
        const char *begin = string;
        const char *end = string + std::strlen(string);
        std::match_results<const char *> matches;
        std::regex_constants::match_flag_type flags =
            std::regex_constants::match_default;
        if (eflags & REG_NOTBOL)
            flags |= std::regex_constants::match_not_bol;
        if (eflags & REG_NOTEOL)
            flags |= std::regex_constants::match_not_eol;

        const std::regex &expression =
            *static_cast<const std::regex *>(preg->implementation);
        if (!std::regex_search(begin, end, matches, expression, flags))
            return REG_NOMATCH;

        if (pmatch != nullptr && nmatch > 0 && !(preg->compile_flags & REG_NOSUB)) {
            const size_t count = std::min(nmatch, matches.size());
            for (size_t i = 0; i < count; ++i) {
                pmatch[i].rm_so = static_cast<size_t>(matches.position(i));
                pmatch[i].rm_eo = pmatch[i].rm_so + static_cast<size_t>(matches.length(i));
            }
            for (size_t i = count; i < nmatch; ++i) {
                pmatch[i].rm_so = static_cast<size_t>(-1);
                pmatch[i].rm_eo = static_cast<size_t>(-1);
            }
        }
        return 0;
    } catch (...) {
        return REG_BADPAT;
    }
}

extern "C" size_t regerror(int errcode, const regex_t *, char *errbuf,
                            size_t errbuf_size)
{
    const char *message = (errcode == REG_ESPACE)
        ? "regular expression allocation failed"
        : (errcode == REG_NOMATCH)
            ? "regular expression did not match"
            : "invalid regular expression";
    const size_t required = std::strlen(message) + 1;
    if (errbuf != nullptr && errbuf_size > 0) {
        std::snprintf(errbuf, errbuf_size, "%s", message);
        errbuf[errbuf_size - 1] = '\0';
    }
    return required;
}

extern "C" void regfree(regex_t *preg)
{
    if (preg == nullptr)
        return;
    delete static_cast<std::regex *>(preg->implementation);
    preg->implementation = nullptr;
    preg->compile_flags = 0;
}
