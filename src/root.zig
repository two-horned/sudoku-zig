const std = @import("std");

fn FastUInt(comptime width: usize) type {
    if (width <= @bitSizeOf(usize)) return usize;
    const bit_bits = @bitSizeOf(usize) - @clz(width - 1);
    return @Int(.unsigned, @shlExact(1, bit_bits));
}

const FastU9 = u16;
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

const UpdateDelta = struct {
    pos_s: FastU81,
    pos_r: FastU9,
    pos_c: FastU9,
    cands: FastU9,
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
    buckets: Buckets(324, 9) = undefined,
    constraint_cache: [324]FastU9 = undefined,

    const Self = @This();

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

    fn updating_choose(self: *Self, idx: usize, val: usize) UpdateDelta {
        const val_jump = 9 * val;
        const houses = lookup[idx];
        const res = b: {
            const sqr_remover = @shlExact(@as(FastU9, 1), @intCast(houses[2]));
            const s_hi = @shlExact(@as(FastU9, 1), @intCast(houses[3]));
            const pos_s = self.pos_indices(2, val_jump + houses[2]) ^ s_hi;
            self.value_masks[val][2] ^= sqr_remover;
            const pos_r = self.pos_indices(0, val_jump + houses[0]);
            const pos_c = self.pos_indices(1, val_jump + houses[1]);
            self.value_masks[val][2] ^= sqr_remover;
            const cands = self.candidates(idx) ^ @shlExact(@as(FastU9, 1), @intCast(val));
            break :b UpdateDelta{
                .pos_s = pos_s,
                .pos_r = pos_r,
                .pos_c = pos_c,
                .cands = cands,
            };
        };
        self.choose(idx, val);
        // decrease (overlapping) value related
        {
            const sr, const sc = mini_lookup[houses[2]];
            const jump = 27 * sr + 3 * sc;
            var pos_s = res.pos_s;
            while (pos_s != 0) : (pos_s &= pos_s - 1) {
                const z, const t = mini_lookup[@ctz(pos_s)];
                const c = jump + 9 * z + t;
                self.buckets.decrease(c);
                inline for (1.., lookup[c][0..3]) |m, i| {
                    const k = 81 * m + val_jump + i;
                    self.buckets.decrease(k);
                }
            }
        }
        // delete stuff
        self.buckets.delete(idx);
        inline for (1.., houses[0..3]) |m, i| self.buckets.delete(81 * m + val_jump + i);
        //decrease row related
        {
            const jump = 9 * houses[0];
            var pos_r = res.pos_r;
            while (pos_r != 0) : (pos_r &= pos_r - 1) {
                const c = jump + @ctz(pos_r);
                self.buckets.decrease(c);
                inline for (2.., lookup[c][1..3]) |m, i| {
                    const k = 81 * m + val_jump + i;
                    self.buckets.decrease(k);
                }
            }
        }
        //decrease col related
        {
            const jump = houses[1];
            var pos_c = res.pos_c;
            while (pos_c != 0) : (pos_c &= pos_c - 1) {
                const c = jump + 9 * @as(usize, @intCast(@ctz(pos_c)));
                self.buckets.decrease(c);
                const c_hs = lookup[c];
                {
                    const k = 81 + val_jump + c_hs[0];
                    self.buckets.decrease(k);
                }
                {
                    const k = 243 + val_jump + c_hs[2];
                    self.buckets.decrease(k);
                }
            }
        }
        // decrease other-values related
        {
            var cands = res.cands;
            while (cands != 0) : (cands &= cands - 1) {
                const v = @ctz(cands);
                inline for (1.., houses[0..3]) |m, i| {
                    const k = 81 * m + 9 * @as(usize, @intCast(v)) + i;
                    self.buckets.decrease(k);
                }
            }
        }
        return res;
    }

    fn updating_unchoose(self: *Self, idx: usize, val: usize, update_delta: UpdateDelta) void {
        const val_jump = 9 * val;
        const houses = lookup[idx][0..3];
        self.choose(idx, val);
        // revive stuff
        self.buckets.restore(idx);
        inline for (1.., houses) |m, i| self.buckets.restore(81 * m + val_jump + i);
        // increase (overlapping) value related
        {
            var pos_s = update_delta.pos_s;
            const sr, const sc = mini_lookup[houses[2]];
            const jump = 27 * sr + 3 * sc;
            while (pos_s != 0) : (pos_s &= pos_s - 1) {
                const z, const t = mini_lookup[@ctz(pos_s)];
                const c = jump + 9 * z + t;
                self.buckets.increase(c);
                inline for (1.., lookup[c][0..3]) |m, i| {
                    const k = 81 * m + val_jump + i;
                    self.buckets.increase(k);
                }
            }
        }
        //increase row related
        {
            var pos_r = update_delta.pos_r;
            const jump = 9 * houses[0];
            while (pos_r != 0) : (pos_r &= pos_r - 1) {
                const c = jump + @ctz(pos_r);
                self.buckets.increase(c);
                inline for (2.., lookup[c][1..3]) |m, i| {
                    const k = 81 * m + val_jump + i;
                    self.buckets.increase(k);
                }
            }
        }
        //increase col related
        {
            var pos_c = update_delta.pos_c;
            const jump = houses[1];
            while (pos_c != 0) : (pos_c &= pos_c - 1) {
                const c = jump + 9 * @as(usize, @intCast(@ctz(pos_c)));
                self.buckets.increase(c);
                const c_hs = lookup[c];
                {
                    const k = 81 + val_jump + c_hs[0];
                    self.buckets.increase(k);
                }
                {
                    const k = 243 + val_jump + c_hs[2];
                    self.buckets.increase(k);
                }
            }
        }
        // increase other-values related
        {
            var cands = update_delta.cands;
            while (cands != 0) : (cands &= cands - 1) {
                const v = @ctz(cands);
                inline for (1.., houses) |m, i| {
                    const k = 81 * m + 9 * @as(usize, @intCast(v)) + i;
                    self.buckets.increase(k);
                }
            }
        }
    }

    fn get_min(self: *const Self) ShowKinds {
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
        self.build_cache();
        self.buckets = @TypeOf(self.buckets).init(
            self,
            Game.weight_fn,
            Game.is_deleted_fn,
        );
        return self.go();
    }

    fn build_cache(self: *Self) void {
        // build cell cache
        {
            const cell_cache: *[81]FastU9 = self.constraint_cache[0..81];
            for (0.., self.house_masks[0]) |row, mask| {
                const row_jump = 9 * row;
                for (0..9) |i| cell_cache[row_jump + i] = mask;
            }
            for (0.., self.house_masks[1]) |col, mask| {
                for (0..9) |i| cell_cache[9 * i + col] &= mask;
            }
            for (0..3) |sr| for (0..3) |sc| {
                const mask = self.house_masks[2][3 * sr + sc];
                const sqr_jump = 27 * sr + 3 * sc;
                for (0..3) |r| {
                    const sqr_row_jump = 9 * r;
                    for (0..3) |c| cell_cache[sqr_jump + sqr_row_jump + c] &= mask;
                }
            };
        }
        // build value cache (rows)
        {
            const row_cache: *[81]FastU9 = self.constraint_cache[81..162];
            for (0.., self.occupied[0]) |row, mask| {
                for (0..9) |i| row_cache[9 * i + row] = mask;
            }
            for (0.., self.value_masks) |val, vmv| {
                const val_jump = 9 * val;
                const col_mask = vmv[1];
                const sqr_mask = vmv[2];
                for (0..3) |i| {
                    const i_jump = 3 * i;
                    const mask = col_mask & get_ray_r(sqr_mask, i);
                    for (0..3) |j| row_cache[val_jump + i_jump + j] &= mask;
                }
            }
        }
        // build value cache (cols)
        {
            const col_cache: *[81]FastU9 = self.constraint_cache[162..243];
            for (0.., self.occupied[1]) |col, mask| {
                for (0..9) |i| col_cache[9 * i + col] = mask;
            }
            for (0.., self.value_masks) |val, vmv| {
                const val_jump = 9 * val;
                const row_mask = vmv[0];
                const sqr_mask = vmv[2];
                for (0..3) |i| {
                    const i_jump = 3 * i;
                    const mask = row_mask & get_ray_c(sqr_mask, i);
                    for (0..3) |j| col_cache[val_jump + i_jump + j] &= mask;
                }
            }
        }
        // build value cache (sqrs)
        {
            const sqr_cache: *[81]FastU9 = self.constraint_cache[243..];
            for (0.., self.occupied[2]) |sqr, mask| {
                for (0..9) |i| sqr_cache[9 * i + sqr] = mask;
            }
            for (0..9, self.value_masks) |val, vmv| {
                const val_jump = 9 * val;
                const row_mask = vmv[0];
                const col_mask = vmv[1];
                for (0..3) |i| {
                    const i_jump = 3 * i;
                    const ray_mask = get_ray_r(row_mask, i);
                    for (0..3) |j| {
                        const yar_mask = get_yar_r(col_mask, j);
                        sqr_cache[val_jump + i_jump + j] &= ray_mask & yar_mask;
                    }
                }
            }
        }
        // popcount everything.
        for (0..324) |i| {
            const c = self.constraint_cache[i];
            self.constraint_cache[i] = @popCount(c);
        }
    }

    fn weight_fn(self: *const Self, c: usize) usize {
        return self.constraint_cache[c];
    }

    fn is_deleted_fn(self: *const Self, c: usize) bool {
        return 0 == switch (c) {
            0...80 => self.frees[3] & @shlExact(@as(FastU81, 1), @intCast(c)),
            81...161 => self.frees[0] & @shlExact(@as(FastU81, 1), @intCast(c - 81)),
            162...242 => self.frees[1] & @shlExact(@as(FastU81, 1), @intCast(c - 162)),
            243...323 => self.frees[2] & @shlExact(@as(FastU81, 1), @intCast(c - 243)),
            else => unreachable,
        };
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
                    const ud = self.updating_choose(idx, c);
                    self.go() catch {
                        self.updating_unchoose(idx, c, ud);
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
                    const ud = self.updating_choose(idx, val);
                    self.go() catch {
                        self.updating_unchoose(idx, val, ud);
                        continue;
                    };
                    return;
                }
            },
        }
        return error.Unsolvable;
    }
};

fn Buckets(length: usize, max_weight: usize) type {
    const wint = std.math.IntFittingRange(0, max_weight);
    const lint = std.math.IntFittingRange(0, length);
    return struct {
        weights: [length]wint,
        buckets: [length]lint,
        heads: [max_weight + 1]lint,
        index: [length]lint,

        const Self = @This();

        pub fn init(ctx: anytype, weight_fn: *const fn (@TypeOf(ctx), usize) usize, is_deleted_fn: *const fn (@TypeOf(ctx), usize) bool) Self {
            var self: Self = undefined;
            for (0..length) |i| self.weights[i] = @intCast(weight_fn(ctx, i));
            var counts: @TypeOf(self.heads) = @splat(0);
            for (self.weights) |w| counts[w] += 1;
            {
                var acc: lint = 0;
                for (counts, 0..) |c, i| {
                    self.heads[i] = acc;
                    acc += c;
                }
            }
            for (self.weights, 0..) |w, i| {
                const c = counts[w];
                const bh = self.heads[w];
                self.buckets[bh + c - 1] = @intCast(i);
                counts[w] -= 1;
            }
            for (self.buckets, 0..) |b, i| self.index[b] = @intCast(i);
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
            self.swap(@intCast(idx), bh);
            self.heads[0] += 1;
            self.weights[idx] = w;
        }

        pub fn restore(self: *Self, idx: usize) void {
            std.debug.assert(self.index[idx] < self.heads[0]);
            const w = self.weights[idx];
            const bt = self.heads[0] - 1;
            self.swap(@intCast(idx), bt);
            self.heads[0] -= 1;
            self.weights[idx] = 0;
            for (0..w) |_| self.increase(idx);
        }

        pub inline fn is_deleted(self: *const Self, idx: usize) bool {
            const res = self.index[idx] < self.heads[0];
            return res;
        }

        pub inline fn weight(self: *const Self, idx: usize) usize {
            const res = self.weights[idx];
            return res;
        }

        inline fn swap(self: *Self, idx: lint, bts: lint) void {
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
            self.heads[w] += 1;
            self.weights[idx] -= 1;
            self.swap(@intCast(idx), bh);
        }

        pub fn increase(self: *Self, idx: usize) void {
            std.debug.assert(self.index[idx] >= self.heads[0]);
            const wn = self.weights[idx] + 1;
            std.debug.assert(wn <= max_weight);
            const bt = self.heads[wn] - 1;
            self.heads[wn] -= 1;
            self.weights[idx] += 1;
            self.swap(@intCast(idx), bt);
        }
    };
}
