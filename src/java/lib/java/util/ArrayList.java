package java.util;

// REAL Java implementation: compiled to bytecode and executed by HolyJVM.
public class ArrayList {
    private Object[] items;
    private int size;

    public ArrayList() {
        items = new Object[16];
        size = 0;
    }

    public boolean add(Object o) {
        if (size == items.length) {
            Object[] bigger = new Object[size * 2];
            for (int i = 0; i < size; i++) bigger[i] = items[i];
            items = bigger;
        }
        items[size] = o;
        size++;
        return true;
    }

    public Object get(int index) { return items[index]; }

    public int size() { return size; }
}
