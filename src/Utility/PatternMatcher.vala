/*
 * PatternMatcher.vala
 *
 * Copyright 2026 souhaiebtar <tarhounisouhaieb@gmail.com>
 *
 * This program is free software; you can redistribute it and/or modify
 * it under the terms of the GNU General Public License as published by
 * the Free Software Foundation; either version 2 of the License, or
 * (at your option) any later version.
 *
 * This program is distributed in the hope that it will be useful,
 * but WITHOUT ANY WARRANTY; without even the implied warranty of
 * MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
 * GNU General Public License for more details.
 *
 * You should have received a copy of the GNU General Public License
 * along with this program; if not, write to the Free Software
 * Foundation, Inc., 51 Franklin Street, Fifth Floor, Boston,
 * MA 02110-1301, USA.
 *
 *
 */

using GLib;

/* Shared pattern matching for the select/filter bar and the content search.
 *
 * Three forms are accepted:
 *   - plain text:   substring match (or prefix when match_start is true)
 *   - glob:         contains * or ?  (e.g. "*.jpg", "img_??.png")
 *   - regular expr: wrapped in slashes, e.g. "/^IMG_[0-9]+\.JPG$/i"
 */

public class PatternMatcher : GLib.Object{

	public static bool is_regex(string pattern){
		if ((pattern == null) || (pattern.length < 2)){ return false; }
		return pattern.has_prefix("/") && (pattern.last_index_of("/") > 0);
	}

	public static bool is_glob(string pattern){
		if (pattern == null){ return false; }
		return pattern.contains("*") || pattern.contains("?");
	}

	/* Parses "/expr/flags" into the expression and flags. Returns false when
	 * the slashes are missing. */

	public static bool parse_regex(string pattern, out string expr, out RegexCompileFlags flags){

		expr = "";
		flags = 0;

		if (!is_regex(pattern)){ return false; }

		int end = pattern.last_index_of("/");
		expr = pattern.substring(1, end - 1);

		string f = pattern.substring(end + 1, pattern.length - end - 1);

		if (f.contains("i")){ flags |= RegexCompileFlags.CASELESS; }
		if (f.contains("m")){ flags |= RegexCompileFlags.MULTILINE; }
		if (f.contains("s")){ flags |= RegexCompileFlags.DOTALL; }

		return true;
	}

	/* Compiles the pattern into the form used for repeated matching.
	 * Returns null when the pattern is plain text or a glob (matched inline). */

	public static Regex? compile(string pattern, out bool is_regex_pattern, out bool is_glob_pattern, out string error){

		is_regex_pattern = false;
		is_glob_pattern = false;
		error = "";

		if (is_regex(pattern)){
			string expr;
			RegexCompileFlags flags;
			parse_regex(pattern, out expr, out flags);
			try {
				is_regex_pattern = true;
				return new Regex(expr, flags, 0);
			}
			catch (Error e){
				error = e.message;
				return null;
			}
		}

		is_glob_pattern = is_glob(pattern);
		return null;
	}

	/* Matches one name against the pattern. 'regex' is the compiled form from
	 * compile(), or null for plain text / glob patterns. */

	public static bool matches(string pattern, string name, bool match_start,
		bool is_regex_pattern, bool is_glob_pattern, Regex? regex){

		if ((pattern == null) || (pattern.length == 0)){ return true; }

		string text = name.down();

		if (is_regex_pattern && (regex != null)){
			return regex.match(text, 0);
		}

		if (is_glob_pattern){
			return glob_match(pattern.down(), text);
		}

		string p = pattern.down();
		if (match_start){ return text.has_prefix(p); }
		return text.contains(p);
	}

	public static bool match_name(string pattern, string name, bool match_start){
		bool is_re, is_glob;
		string err;
		Regex? rx = compile(pattern, out is_re, out is_glob, out err);
		if ((err.length > 0) && is_re){ return false; }
		return matches(pattern, name, match_start, is_re, is_glob, rx);
	}

	/* Glob matching: '*' matches any run of characters, '?' one character.
	 * Iterative with backtracking, so hostile patterns cannot explode. */

	public static bool glob_match(string pattern, string text){

		int p = 0;
		int t = 0;
		int star = -1;
		int mark = 0;

		while (t < text.length){
			if ((p < pattern.length) && (pattern[p] == '?')){
				p++; t++;
			}
			else if ((p < pattern.length) && (pattern[p] == text[t])){
				p++; t++;
			}
			else if ((p < pattern.length) && (pattern[p] == '*')){
				star = p++;
				mark = t;
			}
			else if (star != -1){
				p = star + 1;
				t = ++mark;
			}
			else{
				return false;
			}
		}

		while ((p < pattern.length) && (pattern[p] == '*')){ p++; }

		return p == pattern.length;
	}
}
