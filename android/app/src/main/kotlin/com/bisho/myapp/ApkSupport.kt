package com.bisho.myapp

/** Pure (Android-free) helpers for the language-runtime installer, so they can be unit tested on the JVM. */

internal enum class ApkFailureCategory {
    PERMISSION, READ_ONLY_FS, DISK_FULL, DNS, TLS, CONNECTION, TIMEOUT,
    DATABASE_LOCK, DATABASE, DATABASE_WRITE, CORRUPT_INDEX, INTEGRITY, UNKNOWN
}

internal data class ApkFailure(
    val category: ApkFailureCategory,
    /** True when repeating the same command after a repair may succeed. */
    val retryable: Boolean,
    val evidence: String
)

internal object ApkFailureClassifier {
    private fun firstEvidence(output: String, keywords: List<String>): String {
        for (line in output.lines()) {
            val lower = line.lowercase()
            if (keywords.any { lower.contains(it) }) return line.trim().take(300)
        }
        return ""
    }

    fun classify(output: String): ApkFailure {
        val text = output.lowercase()
        fun match(vararg keys: String): Boolean = keys.any { text.contains(it) }
        val tls = Regex("\\btls\\b").containsMatchIn(text) || match("ssl_client", "certificate", "handshake", "ssl error")
        val integrity = listOf("bad signature", "signature verification", "untrusted", "bad checksum", "checksum mismatch", "integrity")
        if (match(*integrity.toTypedArray())) return ApkFailure(ApkFailureCategory.INTEGRITY, false, firstEvidence(output, integrity))
        val disk = listOf("no space left", "enospc", "disk quota")
        if (match(*disk.toTypedArray())) return ApkFailure(ApkFailureCategory.DISK_FULL, false, firstEvidence(output, disk))
        val readonly = listOf("read-only file system", "erofs")
        if (match(*readonly.toTypedArray())) return ApkFailure(ApkFailureCategory.READ_ONLY_FS, true, firstEvidence(output, readonly))
        val dbWrite = listOf("failed to write database", "system state may be inconsistent")
        if (match(*dbWrite.toTypedArray())) return ApkFailure(ApkFailureCategory.DATABASE_WRITE, true, firstEvidence(output, dbWrite))
        val permission = listOf("permission denied", "eacces", "operation not permitted", "eperm")
        if (match(*permission.toTypedArray())) return ApkFailure(ApkFailureCategory.PERMISSION, true, firstEvidence(output, permission))
        val lock = listOf("database is locked", "unable to lock database", "resource temporarily unavailable")
        if (match(*lock.toTypedArray())) return ApkFailure(ApkFailureCategory.DATABASE_LOCK, true, firstEvidence(output, lock))
        val corrupt = listOf("unexpected end of file", "gzip: invalid", "not a gzip", "bad archive", "truncated", "invalid index")
        if (match(*corrupt.toTypedArray())) return ApkFailure(ApkFailureCategory.CORRUPT_INDEX, true, firstEvidence(output, corrupt))
        val dns = listOf("could not resolve", "name or service not known", "bad address", "temporary failure in name resolution", "nxdomain", "can't resolve")
        if (match(*dns.toTypedArray())) return ApkFailure(ApkFailureCategory.DNS, true, firstEvidence(output, dns))
        if (tls) return ApkFailure(ApkFailureCategory.TLS, true, firstEvidence(output, listOf("tls", "ssl", "certificate", "handshake")))
        val timeout = listOf("timed out", "timeout")
        if (match(*timeout.toTypedArray())) return ApkFailure(ApkFailureCategory.TIMEOUT, true, firstEvidence(output, timeout))
        val connection = listOf("connection refused", "connection reset", "network unreachable", "unable to connect", "temporary error", "no route to host")
        if (match(*connection.toTypedArray())) return ApkFailure(ApkFailureCategory.CONNECTION, true, firstEvidence(output, connection))
        val database = listOf("failed to open apk database", "unable to setup the cache", "/lib/apk/db")
        if (match(*database.toTypedArray())) return ApkFailure(ApkFailureCategory.DATABASE, true, firstEvidence(output, database))
        return ApkFailure(ApkFailureCategory.UNKNOWN, false, output.lines().lastOrNull { it.isNotBlank() }?.trim()?.take(300) ?: "")
    }

    fun lastStage(output: String, default: String): String {
        var stage = default
        for (line in output.lines()) {
            val trimmed = line.trim()
            if (trimmed.startsWith("[bisho-stage] ")) stage = trimmed.removePrefix("[bisho-stage] ").trim()
        }
        return stage
    }
}

internal enum class ApkCacheStrategy(val code: String, val guestPath: String?) {
    TMP_BIND("A", "/tmp/apk-cache"),
    VAR_CACHE("B", "/var/cache/apk"),
    NO_CACHE("C", null);

    fun flag(): String = if (guestPath != null) "--cache-dir $guestPath" else "--no-cache"
    val resumable: Boolean get() = guestPath != null

    companion object {
        fun fromCode(code: String?): ApkCacheStrategy? = values().firstOrNull { it.code == code?.trim() }
    }
}

internal object ApkStrategyChooser {
    fun choose(passed: Map<ApkCacheStrategy, Boolean>, previous: ApkCacheStrategy?): ApkCacheStrategy? {
        if (previous != null && passed[previous] == true) return previous
        for (candidate in listOf(ApkCacheStrategy.VAR_CACHE, ApkCacheStrategy.TMP_BIND, ApkCacheStrategy.NO_CACHE)) {
            if (passed[candidate] == true) return candidate
        }
        return null
    }
}

internal object RuntimeSmokeTests {
    const val OK_MARKER = "BISHO_OK"
    const val PREFIX = "rm -rf /tmp/bisho-t && mkdir -p /tmp/bisho-t && cd /tmp/bisho-t && "
    const val SUFFIX = " && echo BISHO_OK"

    val scripts: Map<String, Pair<String, String>> = mapOf(
        "python" to Pair("python3 -c 'print(6*7)' | grep -qx 42 && (pip3 --version >/dev/null 2>&1 || python3 -m pip --version >/dev/null)", "run"),
        "node" to Pair("node -e 'console.log(6*7)' | grep -qx 42", "run"),
        "java" to Pair("printf 'public class T{public static void main(String[] a){System.out.println(6*7);}}' > T.java && javac T.java && java -cp . T | grep -qx 42", "run"),
        "php" to Pair("php84 -r 'echo 6*7;' | grep -qx 42", "run"),
        "ruby" to Pair("ruby -e 'puts 6*7' | grep -qx 42", "run"),
        "go" to Pair("printf 'package main\\nimport \"fmt\"\\nfunc main(){fmt.Println(6*7)}\\n' > main.go && HOME=/root GOCACHE=/tmp/bisho-t/cache GOPATH=/tmp/bisho-t/path go run main.go | grep -qx 42", "run"),
        "rust" to Pair("printf 'fn main(){println!(\"{}\",6*7);}' > t.rs && rustc t.rs -o t && ./t | grep -qx 42 && cargo --version >/dev/null", "run"),
        "clang" to Pair("printf '#include <stdio.h>\\nint main(){printf(\"%%d\\\\n\",6*7);return 0;}\\n' > t.c && clang-20 t.c -o tc && ./tc | grep -qx 42 && printf '#include <iostream>\\nint main(){std::cout<<6*7<<std::endl;}\\n' > t.cpp && clang++-20 t.cpp -o tcpp && ./tcpp | grep -qx 42", "run"),
        "dotnet" to Pair("dotnet --list-sdks | grep -q . && dotnet --list-runtimes | grep -q .", "partial"),
        "lua" to Pair("lua5.4 -e 'print(6*7)' | grep -qx 42", "run"),
        "perl" to Pair("perl -e 'print 6*7, qq(\\n)' | grep -qx 42", "run"),
        "gcc" to Pair("printf '#include <stdio.h>\\nint main(){printf(\"%%d\\\\n\",6*7);return 0;}\\n' > t.c && gcc t.c -o tc && ./tc | grep -qx 42 && printf '#include <iostream>\\nint main(){std::cout<<6*7<<std::endl;}\\n' > t.cpp && g++ t.cpp -o tcpp && ./tcpp | grep -qx 42", "run"),
        "fortran" to Pair("printf 'program t\\nprint *, 6*7\\nend program t\\n' > t.f90 && gfortran t.f90 -o tf && ./tf | tr -d ' ' | grep -qx 42", "run"),
        "tcl" to Pair("echo 'puts [expr {6*7}]' | tclsh | grep -qx 42", "run"),
        "sqlite" to Pair("sqlite3 :memory: 'select 6*7;' | grep -qx 42", "run"),
        "zsh" to Pair("zsh -c 'echo \\$((6*7))' | grep -qx 42", "run"),
        "erlang" to Pair("erl -noshell -eval 'io:format(\"~p~n\",[6*7]),halt().' | grep -qx 42", "run"),
        "elixir" to Pair("elixir -e 'IO.puts(6*7)' | grep -qx 42", "run"),
        "haskell" to Pair("printf 'main = print (6*7)\\n' > main.hs && runghc main.hs | grep -qx 42", "run"),
        "ocaml" to Pair("printf 'print_int (6*7);;\\n' > t.ml && ocaml t.ml | grep -qx 42", "run"),
        "nim" to Pair("printf 'echo 6*7\\n' > t.nim && nim c -r --hints:off --nimcache:/tmp/bisho-t/nc t.nim | grep -qx 42", "run"),
        "zig" to Pair("printf 'const std = @import(\"std\");\\npub fn main() void { std.debug.print(\"{d}\\\\n\", .{6*7}); }\\n' > t.zig && ZIG_GLOBAL_CACHE_DIR=/tmp/bisho-t/zc ZIG_LOCAL_CACHE_DIR=/tmp/bisho-t/zl zig run t.zig 2>&1 | grep -qx 42", "run"),
        "lisp" to Pair("sbcl --noinform --non-interactive --eval '(format t \"~a~%\" (* 6 7))' | grep -qx 42", "run"),
        "prolog" to Pair("swipl -g 'X is 6*7, write(X), nl' -t halt | grep -qx 42", "run"),
        "r" to Pair("Rscript -e 'cat(6*7)' | grep -qx 42", "run"),
        "typescript" to Pair("printf 'const answer: number = 6*7; console.log(answer);\\n' > main.ts && tsc main.ts --target ES2020 --outDir out && node out/main.js | grep -qx 42", "run"),
        "powershell" to Pair("pwsh -NoLogo -NoProfile -Command 'Write-Output (6*7)' | grep -qx 42", "run"),
        "elixir" to Pair("elixir -e 'IO.puts(6*7)' | grep -qx 42", "run"),
        "dlang" to Pair("printf 'import std.stdio;\\nvoid main(){writeln(6*7);}\\n' > t.d && ldc2 -run t.d | grep -qx 42", "run"),
        "quickjs" to Pair("qjs -e 'console.log(6*7)' | grep -qx 42", "run"),
        "bash" to Pair("bash -c 'echo \\$((6*7))' | grep -qx 42", "run")
    )

    fun script(id: String): String? = scripts[id]?.let { PREFIX + it.first + SUFFIX }
    fun depth(id: String): String = scripts[id]?.second ?: "run"
    fun state(depth: String): String = if (depth == "partial") "partial" else "works"
    fun passed(exitCode: Int, output: String): Boolean = exitCode == 0 && output.lines().any { it.trim() == OK_MARKER }
}
