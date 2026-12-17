package hrt.tools;

import haxe.Constraints.IMap;
import haxe.ds.IntMap;
import haxe.ds.ObjectMap;
import haxe.ds.StringMap;

/**
    Represent a collection of Many <-> Many relationship, i.e a `Left` element can point to multiple `Right` elements and a `Right` element can be pointed by multiple `Left` elements.
    `Left` and `Right` can be Int, String (keyed by value) or objects (keyed by identity). Like `Map`, the implementation is chosen at compile time, so both types must be known where the collection is created.
**/
@:multiType(Left, Right)
@:forward(insert, remove, removeLeft, removeRight, exists, iterAll, iterRights, iterLefts, clear)
abstract ManyToMany<Left, Right>(ManyToManyImpl<Left, Right>) {
    public function new();

    // String and Int are also `{}` : objects must come last, as the first matching @:to is used
    @:to static inline function toSS<L:String, R:String>(t: ManyToManyImpl<L, R>) return new ManyToManyImpl<L, R>(strings(), strings(), strings, strings);
    @:to static inline function toSI<L:String, R:Int>(t: ManyToManyImpl<L, R>) return new ManyToManyImpl<L, R>(strings(), ints(), ints, strings);
    @:to static inline function toIS<L:Int, R:String>(t: ManyToManyImpl<L, R>) return new ManyToManyImpl<L, R>(ints(), strings(), strings, ints);
    @:to static inline function toII<L:Int, R:Int>(t: ManyToManyImpl<L, R>) return new ManyToManyImpl<L, R>(ints(), ints(), ints, ints);
    @:to static inline function toSO<L:String, R:{}>(t: ManyToManyImpl<L, R>) return new ManyToManyImpl<L, R>(strings(), objects(), objects, strings);
    @:to static inline function toIO<L:Int, R:{}>(t: ManyToManyImpl<L, R>) return new ManyToManyImpl<L, R>(ints(), objects(), objects, ints);
    @:to static inline function toOS<L:{}, R:String>(t: ManyToManyImpl<L, R>) return new ManyToManyImpl<L, R>(objects(), strings(), strings, objects);
    @:to static inline function toOI<L:{}, R:Int>(t: ManyToManyImpl<L, R>) return new ManyToManyImpl<L, R>(objects(), ints(), ints, objects);
    @:to static inline function toOO<L:{}, R:{}>(t: ManyToManyImpl<L, R>) return new ManyToManyImpl<L, R>(objects(), objects(), objects, objects);

    static function strings<K, V>() : IMap<K, V> return cast new StringMap<V>();
    static function ints<K, V>() : IMap<K, V> return cast new IntMap<V>();
    static function objects<K:{}, V>() : IMap<K, V> return new ObjectMap<K, V>();
}

private class ManyToManyImpl<Left, Right> {
    var left : IMap<Left, IMap<Right, Bool>>;
    var right : IMap<Right, IMap<Left, Bool>>;
    var newRights : () -> IMap<Right, Bool>;
    var newLefts : () -> IMap<Left, Bool>;

    public function new(left, right, newRights, newLefts) {
        this.left = left;
        this.right = right;
        this.newRights = newRights;
        this.newLefts = newLefts;
    }

    /**
        Add a relation in the collection. Does nothing if it already exists.
    **/
    public function insert(l: Left, r: Right) {
        var rights = left.get(l);
        if (rights == null) {
            rights = newRights();
            left.set(l, rights);
        }
        rights.set(r, true);

        var lefts = right.get(r);
        if (lefts == null) {
            lefts = newLefts();
            right.set(r, lefts);
        }
        lefts.set(l, true);
    }

    /**
        Remove a relation from the collection. Returns false if it didn't exist.
    **/
    public function remove(l: Left, r: Right) : Bool {
        var rights = left.get(l);
        if (rights == null || !rights.remove(r))
            return false;

        if (!rights.iterator().hasNext())
            left.remove(l);

        var lefts = right.get(r);
        lefts.remove(l);
        if (!lefts.iterator().hasNext())
            right.remove(r);

        return true;
    }

    public function removeLeft(l: Left) {
        var prevRs = left.get(l);
        left.remove(l);
        if (prevRs == null)
            return;

        for (r in prevRs.keys()) {
            var lefts = right.get(r);
            lefts.remove(l);
            if (!lefts.iterator().hasNext())
                right.remove(r);
        }
    }

    public function removeRight(r: Right) {
        var prevLs = right.get(r);
        right.remove(r);
        if (prevLs == null)
            return;

        for (l in prevLs.keys()) {
            var rights = left.get(l);
            rights.remove(r);
            if (!rights.iterator().hasNext())
                left.remove(l);
        }
    }

    public function exists(l: Left, r: Right) : Bool {
        var rights = left.get(l);
        return rights != null && rights.exists(r);
    }

    public function iterAll() : KeyValueIterator<Left, Iterator<Right>> {
        // not left.keyValueIterator() : eval DCE removes its MapKeyValueIterator when only called through IMap
        var keys = left.keys();
        return {
            next: () -> {
                var l = keys.next();
                return {key: l, value: left.get(l).keys()};
            },
            hasNext: () -> {
                return keys.hasNext();
            }
        };
    }

    public function iterRights(l: Left) : Iterator<Right> {
        var rights = left.get(l);
        if (rights != null)
            return rights.keys();
        return ([] : Array<Right>).iterator();
    }

    public function iterLefts(r: Right) : Iterator<Left> {
        var lefts = right.get(r);
        if (lefts != null)
            return lefts.keys();
        return ([] : Array<Left>).iterator();
    }

    public function clear() {
        right.clear();
        left.clear();
    }
}
