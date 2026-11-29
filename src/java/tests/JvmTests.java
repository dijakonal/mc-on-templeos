// HolyJVM verification suite: every line printed here is compared against
// the output of the same program on the host JDK.

public class JvmTests {
    static int counter;

    static class Point {
        int x;
        int y;
    }

    static class Shape {
        int sides;
        int sides() { return sides; }
        String name() { return "shape"; }
    }

    static class Triangle extends Shape {
        int sides() { return 3; }
        String name() { return "triangle"; }
    }

    static class Square extends Shape {
        int sides() { return 4; }
        String name() { return "square"; }
    }

    // T1: integer arithmetic, loops, arrays
    static void t1() {
        int sum = 0;
        int[] nums = new int[10];
        for (int i = 0; i < 10; i++) nums[i] = i * i;
        for (int i = 0; i < 10; i++) sum += nums[i];
        System.out.println(sum);                      // 285
        System.out.println(17 / 5);                   // 3
        System.out.println(17 % 5);                   // 2
        System.out.println(-17 / 5);                  // -3
        System.out.println((1 << 10) | 3);            // 1027
        counter += 2;
    }

    // T2: objects, fields, virtual dispatch, inheritance, instanceof
    static void t2() {
        Point p = new Point();
        p.x = 12;
        p.y = 34;
        System.out.println(p.x + p.y);                // 46
        Shape[] shapes = new Shape[3];
        shapes[0] = new Shape();
        shapes[1] = new Triangle();
        shapes[2] = new Square();
        for (int i = 0; i < 3; i++)
            System.out.println(shapes[i].sides());    // 0 3 4
        for (int i = 0; i < 3; i++)
            System.out.println(shapes[i].name());     // shape triangle square
        System.out.println(shapes[1] instanceof Triangle);  // true
        System.out.println(shapes[1] instanceof Square);    // false
        Triangle t = new Triangle();
        System.out.println(t instanceof Shape);       // true
    }

    // T3: strings, StringBuilder, static fields
    static void t3() {
        String a = "hello";
        String b = "world";
        StringBuilder sb = new StringBuilder();
        sb.append(a);
        sb.append(' ');
        sb.append(b);
        sb.append('!');
        sb.append(42);
        String s = sb.toString();
        System.out.println(s);                        // hello world!42
        System.out.println(s.length());               // 15
        System.out.println(s.charAt(6));              // o
        System.out.println(s.substring(6, 11));       // world
        System.out.println(s.indexOf("world"));       // 6
        System.out.println(a.equals("hello"));        // true
        System.out.println(a.equals(b));              // false
        counter += 3;
        System.out.println(counter);                  // 5
    }

    // T4: long arithmetic
    static void t4() {
        long big = 3000000000L;
        long two = 2L;
        System.out.println(big);                      // 3000000000
        System.out.println(big * two);                // 6000000000
        System.out.println(big / 3);                  // 1000000000
        System.out.println(big - 3000000000L);        // 0
    }

    // T5: ArrayList — a real Java library class running as Java
    static void t5() {
        java.util.ArrayList list = new java.util.ArrayList();
        list.add("alpha");
        list.add("beta");
        list.add(new Point());
        System.out.println(list.size());              // 3
        System.out.println((String) list.get(0));     // alpha
        System.out.println((String) list.get(1));     // beta
        for (int i = 0; i < list.size(); i++) {
            Object o = list.get(i);
            System.out.print("item ");
            System.out.println(i);
        }
    }

    // T6: static fields, recursion, Math (a real Java lib class)
    static int fib(int n) {
        if (n < 2) return n;
        return fib(n - 1) + fib(n - 2);
    }

    static void t6() {
        System.out.println(fib(15));                  // 610
        System.out.println(Math.abs(-42));            // 42
        System.out.println(Math.max(3, 9));           // 9
        System.out.println(Math.min(3, 9));           // 3
        counter = 7;
        counter = counter * 6;
        System.out.println(counter);                  // 42
    }

    public static void main(String[] args) {
        t1();
        t2();
        t3();
        t4();
        t5();
        t6();
        System.out.println("ALL DONE");
    }
}
