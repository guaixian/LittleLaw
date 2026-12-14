package main

import (
	"errors"

	"go.etcd.io/bbolt"
)

// 设备身份注册表(TOFU 的"F"):deviceID → 证书指纹 首见登记。
//
// 旧版身份完全自声明:verifyHello 只证明"签名者持有客户端带来的证书
// 私钥",deviceId 是随机 UUID 与证书无绑定——任意恶意客户端可以声明
// 受害者 deviceID,踢线、读删信箱、覆盖推送令牌、劫持信令。
// 现在同一 deviceID 只能对应首次登记的指纹;不一致直接拒绝。
//
// 总量上限:登记是永久性的(TOFU 不能过期回收——过期即允许他人
// 重新绑定同一 deviceID,等于给冒充开后门),所以防 Sybil 刷库只能
// 靠总量封顶:超限拒绝登记并回明确错误,已登记设备照常登录。
// 每条记录 deviceID ≤64B + 指纹 64B + bbolt 开销 ≈ 200B,
// 20 万条 ≈ 40MB 磁盘,正常部署远达不到;触顶意味着滥用或需扩容。
var regBucket = []byte("identities")

const defaultMaxIdentities = 200000

var ErrIdentityConflict = errors.New("deviceId already bound to a different fingerprint")

// ErrRegistryFull 身份登记总量已达上限(仅拒绝新登记)。
var ErrRegistryFull = errors.New("server identity registry is full")

// ErrInvalidIdentity deviceID/指纹格式非法(纵深防御,hello 已先校验)。
var ErrInvalidIdentity = errors.New("invalid deviceId or fingerprint")

type Registry struct {
	db            *bbolt.DB
	maxIdentities int
}

func NewRegistry(db *bbolt.DB) *Registry {
	return &Registry{db: db, maxIdentities: defaultMaxIdentities}
}

func (r *Registry) effectiveMaxIdentities() int {
	if r.maxIdentities <= 0 {
		return defaultMaxIdentities
	}
	return r.maxIdentities
}

// Register 首见登记;已登记且指纹一致 → 幂等通过(不受总量上限影响);
// 不一致 → 冲突;新登记且总量触顶 → ErrRegistryFull。
// 计数器存 __meta__/identities_count,与登记同一事务增减(O(1),
// 不必每次 hello 遍历全表);计数器缺失时遍历现算后写回。
func (r *Registry) Register(deviceID, fingerprint string) error {
	if !deviceIDRe.MatchString(deviceID) || !fingerprintRe.MatchString(fingerprint) {
		return ErrInvalidIdentity
	}
	return r.db.Update(func(tx *bbolt.Tx) error {
		root, err := tx.CreateBucketIfNotExists(regBucket)
		if err != nil {
			return err
		}
		if existing := root.Get([]byte(deviceID)); existing != nil {
			if string(existing) != fingerprint {
				return ErrIdentityConflict
			}
			return nil
		}
		count, ok := readMetaUint(tx, metaBucketKey, identityCntKey)
		if !ok {
			_ = root.ForEach(func(_, _ []byte) error {
				count++
				return nil
			})
		}
		if count >= int64(r.effectiveMaxIdentities()) {
			return ErrRegistryFull
		}
		if err := root.Put([]byte(deviceID), []byte(fingerprint)); err != nil {
			return err
		}
		return writeMetaUint(tx, metaBucketKey, identityCntKey, count+1)
	})
}

// Bound 返回已登记的指纹(无登记返回空)。
func (r *Registry) Bound(deviceID string) (string, error) {
	var fpr string
	err := r.db.View(func(tx *bbolt.Tx) error {
		root := tx.Bucket(regBucket)
		if root == nil {
			return nil
		}
		if v := root.Get([]byte(deviceID)); v != nil {
			fpr = string(v)
		}
		return nil
	})
	return fpr, err
}
