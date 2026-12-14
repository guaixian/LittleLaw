package main

import (
	"errors"
	"strings"
	"testing"

	"go.etcd.io/bbolt"
)

func fpr(c string) string { return strings.Repeat(c, 64) }

// 身份总量上限:触顶拒绝新登记,已登记设备幂等登录不受影响,
// 冲突仍报冲突,被拒者不落库。
func TestRegistryCap(t *testing.T) {
	m, _ := openTestMailbox(t)
	reg := NewRegistry(m.db)
	reg.maxIdentities = 2

	if err := reg.Register("dev-a", fpr("a")); err != nil {
		t.Fatal(err)
	}
	if err := reg.Register("dev-b", fpr("b")); err != nil {
		t.Fatal(err)
	}
	if err := reg.Register("dev-c", fpr("c")); !errors.Is(err, ErrRegistryFull) {
		t.Fatalf("err=%v, want ErrRegistryFull", err)
	}
	if bound, err := reg.Bound("dev-c"); err != nil || bound != "" {
		t.Errorf("rejected identity stored: bound=%q err=%v", bound, err)
	}
	// 已登记:同指纹幂等通过(即使已触顶),异指纹仍冲突。
	if err := reg.Register("dev-a", fpr("a")); err != nil {
		t.Errorf("idempotent re-register at cap: %v", err)
	}
	if err := reg.Register("dev-a", fpr("d")); !errors.Is(err, ErrIdentityConflict) {
		t.Errorf("err=%v, want ErrIdentityConflict", err)
	}
	if n := metaValue(t, m, identityCntKey); n != 2 {
		t.Errorf("identities_count=%d, want 2", n)
	}
}

// 非法 deviceID/指纹不登记、不计数。
func TestRegistryInvalid(t *testing.T) {
	m, _ := openTestMailbox(t)
	reg := NewRegistry(m.db)
	for _, tc := range []struct{ id, fp string }{
		{"bad id", fpr("a")},
		{"a/b", fpr("a")},
		{strings.Repeat("a", 65), fpr("a")},
		{"dev-a", "xyz"},
		{"dev-a", strings.Repeat("A", 64)}, // 指纹须小写 hex
		{"dev-a", ""},
	} {
		if err := reg.Register(tc.id, tc.fp); !errors.Is(err, ErrInvalidIdentity) {
			t.Errorf("Register(%q,%q): err=%v, want ErrInvalidIdentity", tc.id, tc.fp, err)
		}
	}
	if n := metaValue(t, m, identityCntKey); n != 0 {
		t.Errorf("identities_count=%d after invalid registers, want 0", n)
	}
}

// 旧库无计数器时遍历现算:已有登记计入上限。
func TestRegistryCountFallback(t *testing.T) {
	m, _ := openTestMailbox(t)
	// 模拟旧库:直接写 identities 桶,无 __meta__ 计数器。
	err := m.db.Update(func(tx *bbolt.Tx) error {
		root, err := tx.CreateBucketIfNotExists(regBucket)
		if err != nil {
			return err
		}
		return root.Put([]byte("dev-old"), []byte(fpr("a")))
	})
	if err != nil {
		t.Fatal(err)
	}
	reg := NewRegistry(m.db)
	reg.maxIdentities = 1
	if err := reg.Register("dev-new", fpr("b")); !errors.Is(err, ErrRegistryFull) {
		t.Fatalf("err=%v, want ErrRegistryFull (legacy entry counted)", err)
	}
	// 旧设备本身仍可幂等登录。
	if err := reg.Register("dev-old", fpr("a")); err != nil {
		t.Errorf("legacy identity re-register: %v", err)
	}
}
