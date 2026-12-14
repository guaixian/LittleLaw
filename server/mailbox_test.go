package main

import (
	"encoding/json"
	"errors"
	"path/filepath"
	"strings"
	"testing"

	"go.etcd.io/bbolt"
)

func openTestMailbox(t *testing.T) (*Mailbox, string) {
	t.Helper()
	path := filepath.Join(t.TempDir(), "test.db")
	m, err := OpenMailbox(path)
	if err != nil {
		t.Fatalf("OpenMailbox: %v", err)
	}
	t.Cleanup(func() { m.Close() })
	return m, path
}

func metaValue(t *testing.T, m *Mailbox, key []byte) int64 {
	t.Helper()
	var v int64
	err := m.db.View(func(tx *bbolt.Tx) error {
		v, _ = readMetaUint(tx, m.metaBucket, key)
		return nil
	})
	if err != nil {
		t.Fatalf("read meta: %v", err)
	}
	return v
}

func bucketNames(t *testing.T, m *Mailbox) map[string]bool {
	t.Helper()
	names := map[string]bool{}
	err := m.db.View(func(tx *bbolt.Tx) error {
		root := tx.Bucket(mailboxBucket)
		if root == nil {
			return nil
		}
		return root.ForEach(func(k, v []byte) error {
			if v == nil {
				names[string(k)] = true
			}
			return nil
		})
	})
	if err != nil {
		t.Fatalf("list buckets: %v", err)
	}
	return names
}

func recLen(from, data string) int64 {
	rec, _ := json.Marshal(mailRecord{From: from, Data: data})
	return int64(len(rec))
}

// 非法收件人 ID(与 hello 相同的 deviceID 规则)不得建桶、不进记账。
func TestPushInvalidRecipientNoBucket(t *testing.T) {
	m, _ := openTestMailbox(t)
	invalid := []string{
		"", "a b", "a/b", "../etc", "a_b", "a.b", "é",
		strings.Repeat("a", 65), strings.Repeat("x", 10000),
	}
	for _, to := range invalid {
		if _, err := m.Push(to, "sender-1", "data"); !errors.Is(err, ErrInvalidRecipient) {
			t.Errorf("Push(%q): err=%v, want ErrInvalidRecipient", to, err)
		}
	}
	if names := bucketNames(t, m); len(names) != 0 {
		t.Errorf("invalid recipients created buckets: %v", names)
	}
	if total := metaValue(t, m, totalBytesKey); total != 0 {
		t.Errorf("total=%d after invalid pushes, want 0", total)
	}
	// 合法边界:64 字符、连字符与大小写。
	if _, err := m.Push(strings.Repeat("a", 64), "sender-1", "data"); err != nil {
		t.Errorf("64-char id rejected: %v", err)
	}
	if _, err := m.Push("Dev-ABC-123", "sender-1", "data"); err != nil {
		t.Errorf("valid id rejected: %v", err)
	}
}

// 单封超限明确报错且不建桶(旧版误报 ErrBoxFull)。
func TestPushOversizeNoBucket(t *testing.T) {
	m, _ := openTestMailbox(t)
	big := strings.Repeat("x", maxMailDataBytes+1)
	if _, err := m.Push("dev-a", "sender-1", big); !errors.Is(err, ErrMessageTooLarge) {
		t.Fatalf("err=%v, want ErrMessageTooLarge", err)
	}
	if names := bucketNames(t, m); len(names) != 0 {
		t.Errorf("oversize push created buckets: %v", names)
	}
}

// 桶总数上限:触顶只拒绝新建桶,已有桶照常投递;删桶后可再建。
func TestMailboxBucketCap(t *testing.T) {
	m, _ := openTestMailbox(t)
	m.maxBuckets = 2
	if _, err := m.Push("dev-a", "sender-1", "1"); err != nil {
		t.Fatal(err)
	}
	if _, err := m.Push("dev-b", "sender-1", "1"); err != nil {
		t.Fatal(err)
	}
	totalBefore := metaValue(t, m, totalBytesKey)
	if _, err := m.Push("dev-c", "sender-1", "1"); !errors.Is(err, ErrTooManyBuckets) {
		t.Fatalf("err=%v, want ErrTooManyBuckets", err)
	}
	if bucketNames(t, m)["dev-c"] {
		t.Error("bucket created despite cap")
	}
	if total := metaValue(t, m, totalBytesKey); total != totalBefore {
		t.Errorf("total changed on rejected push: %d -> %d", totalBefore, total)
	}
	// 已有桶不受上限影响。
	id, err := m.Push("dev-a", "sender-1", "2")
	if err != nil {
		t.Fatalf("push to existing bucket at cap: %v", err)
	}
	// 删空 dev-a(回收一个桶名额)后 dev-c 可建。
	items, err := m.Fetch("dev-a", 50, 0)
	if err != nil {
		t.Fatal(err)
	}
	ids := make([]uint64, 0, len(items))
	for _, it := range items {
		ids = append(ids, it.ID)
	}
	_ = id
	if err := m.Ack("dev-a", ids); err != nil {
		t.Fatal(err)
	}
	if _, err := m.Push("dev-c", "sender-1", "1"); err != nil {
		t.Fatalf("push after bucket freed: %v", err)
	}
	if n := metaValue(t, m, bucketCountKey); n != 2 {
		t.Errorf("bucket_count=%d, want 2 (dev-b, dev-c)", n)
	}
}

// total 记账:新建桶计固定开销,同桶后续只计记录,Ack 删记录扣
// 记录、删桶扣回开销,最终归零。
func TestMailboxTotalAccounting(t *testing.T) {
	m, _ := openTestMailbox(t)
	from := "sender-1"

	idA1, err := m.Push("dev-a", from, "hello")
	if err != nil {
		t.Fatal(err)
	}
	want := bucketOverheadBytes + recLen(from, "hello")
	if total := metaValue(t, m, totalBytesKey); total != want {
		t.Fatalf("after first push total=%d, want %d (overhead+record)", total, want)
	}

	idA2, err := m.Push("dev-a", from, "world!")
	if err != nil {
		t.Fatal(err)
	}
	want += recLen(from, "world!")
	if total := metaValue(t, m, totalBytesKey); total != want {
		t.Fatalf("same-bucket push total=%d, want %d (no second overhead)", total, want)
	}

	idB1, err := m.Push("dev-b", from, "hi")
	if err != nil {
		t.Fatal(err)
	}
	want += bucketOverheadBytes + recLen(from, "hi")
	if total := metaValue(t, m, totalBytesKey); total != want {
		t.Fatalf("second bucket total=%d, want %d", total, want)
	}
	if n := metaValue(t, m, bucketCountKey); n != 2 {
		t.Fatalf("bucket_count=%d, want 2", n)
	}

	// Ack 一条但桶未空:只扣记录,不扣开销,桶保留。
	if err := m.Ack("dev-a", []uint64{idA1}); err != nil {
		t.Fatal(err)
	}
	want -= recLen(from, "hello")
	if total := metaValue(t, m, totalBytesKey); total != want {
		t.Fatalf("after partial ack total=%d, want %d", total, want)
	}
	if !bucketNames(t, m)["dev-a"] {
		t.Fatal("non-empty bucket deleted")
	}

	// Ack 删空 dev-a:扣记录 + 扣回桶开销,桶与计数同步回收。
	if err := m.Ack("dev-a", []uint64{idA2}); err != nil {
		t.Fatal(err)
	}
	want -= recLen(from, "world!") + bucketOverheadBytes
	if total := metaValue(t, m, totalBytesKey); total != want {
		t.Fatalf("after bucket-deleting ack total=%d, want %d", total, want)
	}
	if bucketNames(t, m)["dev-a"] {
		t.Fatal("empty bucket not deleted")
	}
	if n := metaValue(t, m, bucketCountKey); n != 1 {
		t.Fatalf("bucket_count=%d, want 1", n)
	}

	if err := m.Ack("dev-b", []uint64{idB1}); err != nil {
		t.Fatal(err)
	}
	if total := metaValue(t, m, totalBytesKey); total != 0 {
		t.Fatalf("final total=%d, want 0", total)
	}
	if n := metaValue(t, m, bucketCountKey); n != 0 {
		t.Fatalf("final bucket_count=%d, want 0", n)
	}
}

// recount 与运行期记账同一公式:重算/重启后 total 与桶数不变
// (旧版 recount 把页内已用字节与记录长度双算,重启后凭空跳涨)。
func TestRecountConsistentWithRuntime(t *testing.T) {
	m, path := openTestMailbox(t)
	for _, p := range []struct{ to, data string }{
		{"dev-a", strings.Repeat("x", 1000)},
		{"dev-a", "second"},
		{"dev-b", strings.Repeat("y", 5000)},
		{"dev-c", "z"},
	} {
		if _, err := m.Push(p.to, "sender-1", p.data); err != nil {
			t.Fatal(err)
		}
	}
	totalBefore := metaValue(t, m, totalBytesKey)
	bucketsBefore := metaValue(t, m, bucketCountKey)

	if err := m.recountTotal(); err != nil {
		t.Fatal(err)
	}
	if total := metaValue(t, m, totalBytesKey); total != totalBefore {
		t.Errorf("recount total=%d, runtime total was %d", total, totalBefore)
	}
	if n := metaValue(t, m, bucketCountKey); n != bucketsBefore {
		t.Errorf("recount bucket_count=%d, was %d", n, bucketsBefore)
	}

	// 重启(OpenMailbox 内含 recount)后同样不变,且 Ack 能扣到零。
	if err := m.Close(); err != nil {
		t.Fatal(err)
	}
	m2, err := OpenMailbox(path)
	if err != nil {
		t.Fatal(err)
	}
	defer m2.Close()
	if total := metaValue(t, m2, totalBytesKey); total != totalBefore {
		t.Errorf("after reopen total=%d, want %d", total, totalBefore)
	}
	for _, to := range []string{"dev-a", "dev-b", "dev-c"} {
		items, err := m2.Fetch(to, 50, 0)
		if err != nil {
			t.Fatal(err)
		}
		ids := make([]uint64, 0, len(items))
		for _, it := range items {
			ids = append(ids, it.ID)
		}
		if err := m2.Ack(to, ids); err != nil {
			t.Fatal(err)
		}
	}
	if total := metaValue(t, m2, totalBytesKey); total != 0 {
		t.Errorf("after ack-all total=%d, want 0", total)
	}
	if n := metaValue(t, m2, bucketCountKey); n != 0 {
		t.Errorf("after ack-all bucket_count=%d, want 0", n)
	}
}

// 总量上限检查包含新建桶开销:差 1 字节也拒收且不留空桶。
func TestPushTotalCapIncludesBucketOverhead(t *testing.T) {
	m, _ := openTestMailbox(t)
	data := "hello"
	need := bucketOverheadBytes + recLen("sender-1", data)
	m.totalBytesCap = need - 1
	if _, err := m.Push("dev-a", "sender-1", data); !errors.Is(err, ErrTotalFull) {
		t.Fatalf("err=%v, want ErrTotalFull", err)
	}
	if names := bucketNames(t, m); len(names) != 0 {
		t.Errorf("rejected push left bucket: %v", names)
	}
	if total := metaValue(t, m, totalBytesKey); total != 0 {
		t.Errorf("total=%d after rejected push, want 0", total)
	}
	m.totalBytesCap = need
	if _, err := m.Push("dev-a", "sender-1", data); err != nil {
		t.Fatalf("push exactly at cap: %v", err)
	}
	if total := metaValue(t, m, totalBytesKey); total != need {
		t.Errorf("total=%d, want %d", total, need)
	}
}

// 旧库遗留空桶:recount 已为其计开销,Ack 删桶时对称扣回
// (即使本次没有记录被删)。
func TestAckLegacyEmptyBucketRefundsOverhead(t *testing.T) {
	m, _ := openTestMailbox(t)
	err := m.db.Update(func(tx *bbolt.Tx) error {
		root, err := tx.CreateBucketIfNotExists(mailboxBucket)
		if err != nil {
			return err
		}
		if _, err := root.CreateBucket([]byte("dev-old")); err != nil {
			return err
		}
		if err := writeMetaUint(tx, m.metaBucket, totalBytesKey, bucketOverheadBytes); err != nil {
			return err
		}
		return writeMetaUint(tx, m.metaBucket, bucketCountKey, 1)
	})
	if err != nil {
		t.Fatal(err)
	}
	if err := m.Ack("dev-old", nil); err != nil {
		t.Fatal(err)
	}
	if bucketNames(t, m)["dev-old"] {
		t.Error("empty legacy bucket not deleted")
	}
	if total := metaValue(t, m, totalBytesKey); total != 0 {
		t.Errorf("total=%d, want 0 (overhead refunded)", total)
	}
	if n := metaValue(t, m, bucketCountKey); n != 0 {
		t.Errorf("bucket_count=%d, want 0", n)
	}
}

// Fetch 按字节截断本页;至少返回一条保证分页推进。
func TestFetchByteLimit(t *testing.T) {
	m, _ := openTestMailbox(t)
	data := strings.Repeat("x", 1000)
	for i := 0; i < 5; i++ {
		if _, err := m.Push("dev-a", "sender-1", data); err != nil {
			t.Fatal(err)
		}
	}
	itemBytes := recLen("sender-1", data) + 24

	items, err := m.Fetch("dev-a", 50, 2*itemBytes)
	if err != nil {
		t.Fatal(err)
	}
	if len(items) != 2 {
		t.Errorf("fetch with 2-item byte budget got %d items, want 2", len(items))
	}

	items, err = m.Fetch("dev-a", 50, itemBytes-1)
	if err != nil {
		t.Fatal(err)
	}
	if len(items) != 1 {
		t.Errorf("fetch with sub-item budget got %d items, want 1 (progress)", len(items))
	}

	items, err = m.Fetch("dev-a", 50, 0)
	if err != nil {
		t.Fatal(err)
	}
	if len(items) != 5 {
		t.Errorf("fetch unlimited bytes got %d items, want 5", len(items))
	}

	items, err = m.Fetch("dev-a", 3, 0)
	if err != nil {
		t.Fatal(err)
	}
	if len(items) != 3 {
		t.Errorf("fetch limit=3 got %d items, want 3", len(items))
	}
}
