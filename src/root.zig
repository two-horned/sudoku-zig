const std = @import("std");

fn FastUInt(comptime width: usize) type {
    if (width <= @bitSizeOf(usize)) return usize;
    const bit_bits = @bitSizeOf(usize) - @clz(width - 1);
    return @Int(.unsigned, @shlExact(1, bit_bits));
}

const FastU9 = FastUInt(9);
const FastU81 = FastUInt(81);

const lookup = b: {
    var tmp: [81][4]u8 = undefined;
    for (0..3) |i| for (0..3) |j| for (0..3) |k| for (0..3) |l| {
        const row = 3 * i + k;
        const col = 3 * j + l;
        const sqr = 3 * i + j;
        const ant = 3 * k + l;
        tmp[27 * i + 3 * j + 9 * k + l] = .{ row, col, sqr, ant };
    };
    break :b tmp;
};

const rev_lookup = b: {
    var tmp: [3][9][9]u8 = undefined;
    for (0..81) |idx| {
        const i, const j, const k, const l = lookup[idx];
        tmp[0][i][j] = idx;
        tmp[1][j][i] = idx;
        tmp[2][k][l] = idx;
    }
    break :b tmp;
};

const ray_maker = b: {
    var tmp: [8]FastU9 = @splat(0);
    for (0..8) |i| {
        var f = i;
        while (f != 0) : (f &= f - 1) {
            const c = @ctz(f);
            tmp[i] ^= @shlExact(0b111, 3 * c);
        }
    }
    break :b tmp;
};

const mini_lookup = b: {
    var tmp: [9][2]u8 = undefined;
    for (0..9) |i| tmp[i] = .{ i / 3, i % 3 };
    break :b tmp;
};

fn get_ray_r(mask: FastU9, i: usize) FastU9 {
    const j = 0b111 & mask >> @intCast(3 * i);
    return ray_maker[j];
}

fn get_ray_c(mask: FastU9, i: usize) FastU9 {
    return 0b111 * (0b1001001 & mask >> @intCast(i));
}

fn get_yar_r(mask: FastU9, i: usize) FastU9 {
    return 0b1001001 * (0b111 & mask >> @intCast(3 * i));
}

const EvalError = error{Unsolvable};

const ShowKinds = union(enum) {
    pickidx: struct { u8, FastU9 },
    pickval: struct { [2]u8, FastU9 },
    failed,
    solved,
};

fn translate(vht: [2]u8, idx: usize) struct { usize, usize } {
    const ht, const id = vht;
    const val, const hi, _, _ = lookup[id];
    const true_idx = rev_lookup[ht][hi][idx];
    return .{ true_idx, val };
}

pub const Game = struct {
    board: [81]u8 = undefined,
    frees: [4]FastU81 = @splat(0x1FFFFFFFFFFFFFFFFFFFF),
    occupied: [3][9]FastU9 = @splat(@splat(0x1FF)),
    house_masks: [3][9]FastU9 = @splat(@splat(0x1FF)),
    value_masks: [9][3]FastU9 = @splat(@splat(0x1FF)),
    buckets: Buckets(@This(), 324, 9) = undefined,

    const Self = @This();

    fn verify_constraints(self: *const Self) void {
        //
        for (0..81) |i| {
            const m = @shlExact(@as(FastU81, 1), @intCast(i));
            if (self.frees[3] & m == 0) {
                if (!self.buckets.is_deleted(i)) {
                    std.debug.print("Cell {} should've been deleted\n", .{i});
                    unreachable;
                }
            } else {
                const w = self.buckets.weights[i];
                const expected_w = self.weight_fn(i);
                if (w != expected_w) {
                    std.debug.print("min = {}, w = {}, expected_w = {}, heads[0] = {}, index[min] = {} \n", .{
                        i,
                        w,
                        expected_w,
                        self.buckets.heads[0],
                        self.buckets.index[i],
                    });
                    unreachable;
                }
            }
        }
    }

    pub fn choose(self: *Self, idx: usize, val: usize) void {
        const mask = @shlExact(@as(FastU9, 1), @intCast(val));
        const houses = lookup[idx];
        const val_jump = 9 * val;
        self.board[idx] = @intCast(val);
        self.frees[3] ^= @shlExact(@as(FastU81, 1), @intCast(idx));
        inline for (0..3) |ht| {
            const hi = houses[ht];
            self.frees[ht] ^= @shlExact(@as(FastU81, 1), @intCast(val_jump + hi));
            self.house_masks[ht][hi] ^= mask;
            self.value_masks[val][ht] ^= @shlExact(@as(FastU9, 1), @intCast(hi));
            self.occupied[ht][hi] ^= @shlExact(@as(FastU9, 1), @intCast(houses[ht ^ 1]));
        }
    }

    fn diff_slow(self: *const Self, idx: usize, val: usize) FastU81 {
        const row, const col, const sqr, _ = lookup[idx];
        const val_bit = @shlExact(@as(FastU9, 1), @intCast(val));
        var result: FastU81 = 0;

        var free = self.frees[3] ^ @shlExact(@as(FastU81, 1), @intCast(idx));
        while (free != 0) : (free &= free - 1) {
            const i = @ctz(free);
            const r, const c, const s, _ = lookup[i];
            if (row != r and col != c and sqr != s) continue;
            if (self.candidates(i) & val_bit == 0) continue;
            result ^= @shlExact(@as(FastU81, 1), @intCast(i));
        }
        return result;
    }

    fn diff(self: *const Self, idx: usize, val: usize) FastU81 {
        const cm1: FastU81 = 0x1008040201008040201;
        const cm2: FastU81 = 0x10101010101010101;
        const r, const c, const s, _ = lookup[idx];
        const vmv = &self.value_masks[val];
        const pos_r: FastU81 = b: {
            const rwhi, _ = mini_lookup[r];
            break :b vmv[1] & get_ray_r(vmv[2], rwhi);
        };
        const pos_c: FastU81 = b: {
            const rwhi, _ = mini_lookup[c];
            break :b vmv[0] & get_ray_c(vmv[2], rwhi);
        };
        const pos_s: FastU81 = b: {
            const rwhi, const clhi = mini_lookup[s];
            break :b get_ray_r(vmv[0], rwhi) & get_yar_r(vmv[1], clhi);
        };
        const r_pos = @shlExact(pos_r, @intCast(9 * r));
        const c_spread = 0xFF & pos_c | @shlExact(0x100 & pos_c, 8);
        const c_pos = @shlExact(cm1 & (cm2 * c_spread), c);
        const s_prep = @shrExact(0x70381C0 & 0b1001001 * (0x7007007 & 0x40201 * pos_s), 6);
        const sr, const sc = mini_lookup[s];
        const s_pos = @shlExact(s_prep, @intCast(27 * sr + 3 * sc));
        const free = self.frees[3] ^ @shlExact(@as(FastU81, 1), @intCast(idx));
        const result = free & (r_pos | c_pos | s_pos);
        const expected = self.diff_slow(idx, val);
        if (result != expected) {
            std.debug.print(
                "result:\n{b}\n\nexpected:\n{b}\n\nvmv: {b}\t{b}\t{b},\tidx: {} (row={}, col={}, sqr={})\nfree: {b}\n",
                .{ result, expected, pos_r, pos_c, pos_s, idx, r, c, s, free },
            );
            std.debug.print(
                "r_pos:\n{b}\n\nc_pos:\n{b}\n\ns_pos:\n{b}\n",
                .{ r_pos & free, c_pos & free, s_pos & free },
            );
            unreachable;
        }
        return result;
    }

    fn updating_choose(self: *Self, idx: usize, val: usize) void {
        const val_jump = 9 * val;
        const houses = lookup[idx][0..3];
        var to_decr = self.diff_slow(idx, val);
        var cands = self.candidates(idx) ^ @shlExact(@as(FastU9, 1), @intCast(val));
        self.choose(idx, val);
        // decrease value related
        while (to_decr != 0) : (to_decr &= to_decr - 1) {
            const c = @ctz(to_decr);
            self.buckets.decrease(c);
            inline for (1.., lookup[c][0..3]) |m, i| {
                const k = 81 * m + val_jump + i;
                // if (self.buckets.is_deleted(k)) {
                //     std.debug.print(
                //         "Already deleted(to_decr): idx={d}, val={d}, c={d}, m={d}, i={d}, k={d}\n",
                //         .{ idx, val, c, m, i, k },
                //     );
                //     unreachable;
                // }
                self.buckets.decrease(k);
            }
        }
        to_decr = undefined;
        // delete stuff
        self.buckets.delete(idx);
        inline for (1.., houses) |m, i|
            self.buckets.delete(81 * m + val_jump + i);
        // decrease other-values related
        while (cands != 0) : (cands &= cands - 1) {
            const v = @ctz(cands);
            inline for (1.., houses) |m, i| {
                const k = 81 * m + 9 * v + i;
                // if (self.buckets.is_deleted(k)) {
                //     std.debug.print(
                //         "Already deleted(cand): idx={d}, val={d}, v={d}, m={d}, i={d}, k={d}\n",
                //         .{ idx, val, v, m, i, k },
                //     );
                //     unreachable;
                // }
                self.buckets.decrease(k);
            }
        }
        cands = undefined;
    }

    fn updating_unchoose(self: *Self, idx: usize, val: usize) void {
        const val_jump = 9 * val;
        const houses = lookup[idx][0..3];
        self.choose(idx, val);
        // increase other-values related
        {
            var cands = self.candidates(idx) ^ @shlExact(@as(FastU9, 1), @intCast(val));
            while (cands != 0) : (cands &= cands - 1) {
                const v = @ctz(cands);
                inline for (1.., houses) |m, i| {
                    const k = 81 * m + 9 * v + i;
                    self.buckets.increase(k);
                }
            }
        }
        // revive stuff
        self.buckets.restore(idx);
        inline for (1.., houses) |m, i|
            self.buckets.restore(81 * m + val_jump + i);
        // increase value related
        {
            var to_incr = self.diff_slow(idx, val);
            while (to_incr != 0) : (to_incr &= to_incr - 1) {
                const c = @ctz(to_incr);
                self.buckets.increase(c);
                inline for (1..4, lookup[c][0..3]) |m, i| {
                    const k = 81 * m + val_jump + i;
                    self.buckets.increase(k);
                }
            }
        }
    }

    fn get_min(self: *const Self) ShowKinds {
        _ = self.verify_constraints();
        if (self.buckets.is_empty()) return .solved;
        const min = self.buckets.get_min();
        const w = self.buckets.weight(min);
        if (w == 0) return .failed;
        return switch (min) {
            0...80 => .{ .pickidx = .{ @intCast(min), self.candidates(min) } },
            81...161 => b: {
                const c: u8 = @intCast(min - 81);
                const cands = self.pos_indices(0, c);
                break :b .{ .pickval = .{ .{ 0, c }, cands } };
            },
            162...242 => b: {
                const c: u8 = @intCast(min - 162);
                const cands = self.pos_indices(1, c);
                break :b .{ .pickval = .{ .{ 1, c }, cands } };
            },
            243...323 => b: {
                const c: u8 = @intCast(min - 243);
                const cands = self.pos_indices(2, c);
                break :b .{ .pickval = .{ .{ 2, c }, cands } };
            },
            else => unreachable,
        };
    }

    fn candidates(self: *const Self, idx: usize) FastU9 {
        const i, const j, const k, _ = lookup[idx];
        return self.house_masks[0][i] & self.house_masks[1][j] & self.house_masks[2][k];
    }

    fn pos_indices(self: *const Self, comptime ht: usize, id: usize) FastU9 {
        const val, const hi, _, _ = lookup[id];
        const rwhi, const clhi = mini_lookup[hi];
        const vmv = &self.value_masks[val];
        return self.occupied[ht][hi] &
            switch (ht) {
                0 => vmv[1] & get_ray_r(vmv[2], rwhi),
                1 => vmv[0] & get_ray_c(vmv[2], rwhi),
                2 => get_ray_r(vmv[0], rwhi) & get_yar_r(vmv[1], clhi),
                else => unreachable,
            };
    }

    pub fn eval(self: *Self) EvalError!void {
        self.buckets = @TypeOf(self.buckets).init(
            self,
            Game.weight_fn,
            Game.is_deleted_fn,
        );
        self.verify_constraints();
        return self.go();
    }

    fn weight_fn(self: *const Self, c: usize) usize {
        return @popCount(switch (c) {
            0...80 => self.candidates(c),
            81...161 => self.pos_indices(0, @intCast(c - 81)),
            162...242 => self.pos_indices(1, @intCast(c - 162)),
            243...323 => self.pos_indices(2, @intCast(c - 243)),
            else => unreachable,
        });
    }

    fn is_deleted_fn(self: *const Self, c: usize) bool {
        return 0 == @popCount(switch (c) {
            0...80 => self.frees[3] & @shlExact(@as(FastU81, 1), @intCast(c)),
            81...161 => self.frees[0] & @shlExact(@as(FastU81, 1), @intCast(c - 81)),
            162...242 => self.frees[1] & @shlExact(@as(FastU81, 1), @intCast(c - 162)),
            243...323 => self.frees[2] & @shlExact(@as(FastU81, 1), @intCast(c - 243)),
            else => unreachable,
        });
    }

    fn go(self: *Self) EvalError!void {
        const sbf = self.get_min();
        switch (sbf) {
            .solved => return,
            .failed => return error.Unsolvable,
            .pickidx => |ok| {
                const idx, var cands = ok;
                while (cands != 0) : (cands &= cands - 1) {
                    const c = @ctz(cands);
                    self.updating_choose(idx, c);
                    self.go() catch {
                        self.updating_unchoose(idx, c);
                        continue;
                    };
                    return;
                }
            },
            .pickval => |ok| {
                const vti, var cands = ok;
                while (cands != 0) : (cands &= cands - 1) {
                    const c = @ctz(cands);
                    const idx, const val = translate(vti, c);
                    self.updating_choose(idx, val);
                    self.go() catch {
                        self.updating_unchoose(idx, val);
                        continue;
                    };
                    return;
                }
            },
        }
        return error.Unsolvable;
    }
};

fn Buckets(context: type, length: usize, max_weight: usize) type {
    // const wint = std.math.IntFittingRange(0, max_weight);
    // const lint = std.math.IntFittingRange(0, length);
    return struct {
        weights: [length]usize,
        buckets: [length]usize,
        heads: [max_weight + 1]usize,
        index: [length]usize,
        ctx: *const context,
        weight_fn: *const fn (*const context, usize) usize,
        is_deleted_fn: *const fn (*const context, usize) bool,

        const Self = @This();

        pub fn init(ctx: *const context, weight_fn: *const fn (*const context, usize) usize, is_deleted_fn: *const fn (*const context, usize) bool) Self {
            var self: Self = undefined;
            self.ctx = ctx;
            self.weight_fn = weight_fn;
            self.is_deleted_fn = is_deleted_fn;
            for (0..length) |i| self.weights[i] = weight_fn(ctx, i);
            var counts: @TypeOf(self.heads) = @splat(0);
            for (self.weights) |w| counts[w] += 1;
            {
                var acc: usize = 0;
                for (counts, 0..) |c, i| {
                    self.heads[i] = acc;
                    acc += c;
                }
            }
            for (self.weights, 0..) |w, i| {
                const c = counts[w];
                const bh = self.heads[w];
                self.buckets[bh + c - 1] = i;
                counts[w] -= 1;
            }
            for (self.buckets, 0..) |b, i| self.index[b] = i;
            for (0..length) |i| if (is_deleted_fn(ctx, i)) self.delete(i);
            return self;
        }

        pub inline fn size(self: *const Self) usize {
            return length - self.heads[0];
        }

        pub inline fn is_empty(self: *const Self) bool {
            return self.size() == 0;
        }

        pub inline fn get_min(self: *const Self) usize {
            std.debug.assert(!self.is_empty());
            const min = self.buckets[self.heads[0]];
            return min;
        }

        pub fn delete_min(self: *Self) usize {
            const min = self.get_min();
            const w = self.weights[min];
            {
                var i = w;
                while (i != 0) : (i -= 1) self.heads[i] += 1;
            }
            self.heads[0] += 1;
            return min;
        }

        pub fn delete(self: *Self, idx: usize) void {
            std.debug.assert(self.index[idx] >= self.heads[0]);
            const w = self.weights[idx];
            const bh = self.heads[0];
            for (0..w) |_| self.decrease(idx);
            self.swap(idx, bh);
            self.heads[0] += 1;
            self.weights[idx] = w;
            _ = self.is_deleted(idx);
        }

        pub fn restore(self: *Self, idx: usize) void {
            std.debug.assert(self.index[idx] < self.heads[0]);
            const w = self.weights[idx];
            const bt = self.heads[0] - 1;
            self.swap(idx, bt);
            self.heads[0] -= 1;
            self.weights[idx] = 0;
            for (0..w) |_| self.increase(idx);
            _ = self.is_deleted(idx);
        }

        pub inline fn is_deleted(self: *const Self, idx: usize) bool {
            const res = self.index[idx] < self.heads[0];
            std.debug.assert(res == self.is_deleted_fn(self.ctx, idx));
            return res;
        }

        pub inline fn weight(self: *const Self, idx: usize) usize {
            const res = self.weights[idx];
            std.debug.assert(res == self.weight_fn(self.ctx, idx));
            return res;
        }

        inline fn swap(self: *Self, idx: usize, bts: usize) void {
            const bi = self.index[idx];
            const bucket_content = self.buckets[bts];
            self.buckets[bi] = bucket_content;
            self.buckets[bts] = idx;
            self.index[bucket_content] = bi;
            self.index[idx] = bts;
        }

        pub fn decrease(self: *Self, idx: usize) void {
            std.debug.assert(self.index[idx] >= self.heads[0]);
            const w = self.weights[idx];
            std.debug.assert(w > 0);
            const bh = self.heads[w];
            self.swap(idx, bh);
            self.heads[w] += 1;
            self.weights[idx] -= 1;
        }

        pub fn increase(self: *Self, idx: usize) void {
            std.debug.assert(self.index[idx] >= self.heads[0]);
            const wn = self.weights[idx] + 1;
            std.debug.assert(wn <= max_weight);
            const bt = self.heads[wn] - 1;
            self.swap(idx, bt);
            self.heads[wn] -= 1;
            self.weights[idx] += 1;
        }
    };
}
