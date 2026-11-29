package java.lang;

// REAL Java implementation: these methods are compiled to bytecode and
// executed by HolyJVM itself — this library runs as Java on TempleOS.
public final class Math {
    public static int abs(int a) { return a < 0 ? -a : a; }
    public static int max(int a, int b) { return a > b ? a : b; }
    public static int min(int a, int b) { return a < b ? a : b; }
    public static long abs(long a) { return a < 0 ? -a : a; }
    public static long max(long a, long b) { return a > b ? a : b; }
    public static long min(long a, long b) { return a < b ? a : b; }
}
