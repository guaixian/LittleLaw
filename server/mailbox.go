package main

import (
	"encoding/binary"
	"encoding/json"
	"errors"
	"fmt"
	"time"

	"go.etcd.io/bbolt"
)

// 离线邮箱:bbolt 持久化。根 bucket "mailbox",每个接收方一个子 bucket,
// 顺序自增 key,值为 JSON{from,data}。服务器只见密文。
//
// 配额:每箱最多 [boxCap] 条 / [boxBytesCap] 字节,全库合计
// [totalBytesCap] 字节,子桶(收件人)总数最多 [maxBuckets] 个。
// 超限拒收(ErrBoxFull / ErrTotalFull / ErrTooManyBuckets),防刷爆磁盘。
// 仅有总量字节上限不够:攻击者可用海量不同收件人 ID 各塞一封极小
// 信件,每桶在 bbolt 里至少占内联桶元数据乃至一整页,字节记账若只
// 算信件本身,桶数量可以无界膨胀(文件/inode 式耗尽)。故桶数单设
// 上限,且每新建一桶向 total 计固定开销 [bucketOverheadBytes]。
//
// 记账:总字节数与桶数存在 __meta__/,读写都在同一个 bbolt Update
// 事务里(bbolt 单写者串行,天然免锁)——旧版 Push 加/ Ack 减跨事务
// 无锁读改写存在竞争(go test -race 必报),计数丢失更新可绕过配额;
// 重启后的初始值也由精确遍历求和得出(旧版按"每封 32B"估算,
// 实际单封最大 ~350KB,重启后计数几乎归零,2GiB 上限形同虚设)。
//
// total 的定义(运行期与 recount 必须一致,同一公式):
//
//	total = Σ_桶 (bucketOverheadBytes + Σ_记录 len(记录JSON))
//
// Push 新建桶 +开销、每封 +len(记录);Ack 删记录 -len(记录)、
// 桶空被删时 -开销。recount 按同一公式遍历重算。旧版 recount 把
// Stats 的 BranchInuse+LeafInuse(页内已用字节,本就包含记录值)
// 再与 Σlen(记录) 相加,记录被双算,重启后 total 凭空跳涨、与
// 运行期记账对不齐;且运行期从不计桶开销,海量小桶几乎免费。
type Mailbox struct {
	db            *bbolt.DB
	boxCap        int
	boxBytesCap   int64
	totalBytesCap int64
	maxBuckets    int
	metaBucket    []byte
}

const (
	// bucketOverheadBytes 每桶固定记账开销:bbolt 子桶至少占内联桶
	// 元数据,长大后独占一页(默认页 4KiB)。按一页计是保守上界,
	// 使 total 上限对"海量小桶"同样有效。
	bucketOverheadBytes = 4096

	// defaultMaxMailboxBuckets 桶总数上限。10 万桶 × 4KiB 开销
	// ≈ 400MiB 记账(远在 2GiB 总量内,桶数上限先触发),真实磁盘
	// 占用同量级;正常部署的设备数远低于此,触顶只可能是滥用或
	// 需要管理员扩容。已存在的桶不受影响,仅拒绝新建桶。
	defaultMaxMailboxBuckets = 100000

	// maxMailDataBytes 单封密文上限(协议信封远小于此)。
	maxMailDataBytes = 256 << 10
)

var (
	mailboxBucket  = []byte("mailbox")
	metaBucketKey  = []byte("__meta__")
	totalBytesKey  = []byte("total_bytes")
	bucketCountKey = []byte("bucket_count")
	identityCntKey = []byte("identities_count")
)

// ErrBoxFull 单个邮箱已满(收件方长期不上线拉取)。
var ErrBoxFull = errors.New("mailbox of recipient is full")

// ErrTotalFull 全库配额用尽(服务器管理员需扩容)。
var ErrTotalFull = errors.New("server mailbox storage is full")

// ErrTooManyBuckets 收件人桶总数已达上限(仅拒绝新建桶)。
var ErrTooManyBuckets = errors.New("too many mailbox recipients")

// ErrInvalidRecipient 收件人 ID 格式非法(与 hello 的 deviceID 同规则)。
var ErrInvalidRecipient = errors.New("invalid recipient deviceId")

// ErrMessageTooLarge 单封密文超过上限。
var ErrMessageTooLarge = errors.New("message too large")

func OpenMailbox(path string) (*Mailbox, error) {
	db, err := bbolt.Open(path, 0o600, &bbolt.Options{Timeout: 2 * time.Second})
	if err != nil {
		return nil, fmt.Errorf("open mailbox db: %w", err)
	}
	m := &Mailbox{
		db:            db,
		boxCap:        500,      // 每箱最多 500 封
		boxBytesCap:   16 << 20, // 每箱 16 MiB
		totalBytesCap: 2 << 30,  // 全库 2 GiB
		maxBuckets:    defaultMaxMailboxBuckets,
		metaBucket:    metaBucketKey,
	}
	if err := m.recountTotal(); err != nil {
		db.Close()
		return nil, fmt.Errorf("mailbox recount: %w", err)
	}
	return m, nil
}

// recountTotal 启动时按记账公式精确遍历重算 total 与桶数,
// 写入 meta 作为后续事务内记账的基线。
func (m *Mailbox) recountTotal() error {
	return m.db.Update(func(tx *bbolt.Tx) error {
		var total, buckets int64
		root := tx.Bucket(mailboxBucket)
		if root != nil {
			err := root.ForEach(func(k, v []byte) error {
				if v != nil {
					return nil // 根桶下只应有子桶;杂散键不计
				}
				buckets++
				total += bucketOverheadBytes
				return root.Bucket(k).ForEach(func(_, mv []byte) error {
					total += int64(len(mv))
					return nil
				})
			})
			if err != nil {
				return err
			}
		}
		if err := writeMetaUint(tx, m.metaBucket, totalBytesKey, total); err != nil {
			return err
		}
		return writeMetaUint(tx, m.metaBucket, bucketCountKey, buckets)
	})
}

func (m *Mailbox) Close() error { return m.db.Close() }

type mailRecord struct {
	From string `json:"from"`
	Data string `json:"data"`
}

// ---- __meta__ 计数器(与 mailbox/identities 同库同事务) ----

func readMetaUint(tx *bbolt.Tx, metaBucket, key []byte) (int64, bool) {
	meta := tx.Bucket(metaBucket)
	if meta == nil {
		return 0, false
	}
	if v := meta.Get(key); v != nil && len(v) == 8 {
		return int64(binary.BigEndian.Uint64(v)), true
	}
	return 0, false
}

func writeMetaUint(tx *bbolt.Tx, metaBucket, key []byte, val int64) error {
	meta, err := tx.CreateBucketIfNotExists(metaBucket)
	if err != nil {
		return err
	}
	if val < 0 {
		val = 0
	}
	var tb [8]byte
	binary.BigEndian.PutUint64(tb[:], uint64(val))
	return meta.Put(key, tb[:])
}

func (m *Mailbox) readTotalLocked(tx *bbolt.Tx) int64 {
	total, _ := readMetaUint(tx, m.metaBucket, totalBytesKey)
	return total
}

// bucketCountLocked 读桶数计数器;缺失(旧库/未走 recount)时遍历
// 现算,调用方在同事务写回,之后走 O(1) 计数器。
func (m *Mailbox) bucketCountLocked(tx *bbolt.Tx, root *bbolt.Bucket) int64 {
	if n, ok := readMetaUint(tx, m.metaBucket, bucketCountKey); ok {
		return n
	}
	var n int64
	if root != nil {
		_ = root.ForEach(func(_, v []byte) error {
			if v == nil {
				n++
			}
			return nil
		})
	}
	return n
}

func (m *Mailbox) effectiveMaxBuckets() int {
	if m.maxBuckets <= 0 {
		return defaultMaxMailboxBuckets
	}
	return m.maxBuckets
}

// 投递一封(返回序号)。超配额返回 ErrBoxFull / ErrTotalFull /
// ErrTooManyBuckets;收件人格式非法返回 ErrInvalidRecipient 且不建桶。
func (m *Mailbox) Push(to, from, data string) (uint64, error) {
	// 与 hello 相同的 deviceID 校验:非法 ID 不进库、不建桶。
	// (client 层已先校验并回 error 帧,这里是纵深防御。)
	if !deviceIDRe.MatchString(to) {
		return 0, ErrInvalidRecipient
	}
	if len(data) > maxMailDataBytes {
		return 0, ErrMessageTooLarge
	}
	var id uint64
	rec, _ := json.Marshal(mailRecord{From: from, Data: data})
	recBytes := int64(len(rec))
	err := m.db.Update(func(tx *bbolt.Tx) error {
		root, err := tx.CreateBucketIfNotExists(mailboxBucket)
		if err != nil {
			return err
		}
		box := root.Bucket([]byte(to))
		isNew := box == nil
		buckets := m.bucketCountLocked(tx, root)
		if isNew && buckets >= int64(m.effectiveMaxBuckets()) {
			return ErrTooManyBuckets
		}
		if !isNew {
			stats := box.Stats()
			boxBytes := int64(stats.BranchInuse + stats.LeafInuse + stats.BucketN*16)
			if stats.KeyN >= m.boxCap {
				return ErrBoxFull
			}
			if boxBytes+recBytes > m.boxBytesCap {
				return ErrBoxFull
			}
		}
		// 总量检查含新建桶开销(同一事务内读 total,单写者串行)。
		charge := recBytes
		if isNew {
			charge += bucketOverheadBytes
		}
		total := m.readTotalLocked(tx)
		if total+charge > m.totalBytesCap {
			return ErrTotalFull
		}
		if isNew {
			box, err = root.CreateBucket([]byte(to))
			if err != nil {
				return err
			}
		}
		seq, err := box.NextSequence()
		if err != nil {
			return err
		}
		id = seq
		var key [8]byte
		binary.BigEndian.PutUint64(key[:], seq)
		if err := box.Put(key[:], rec); err != nil {
			return err
		}
		if err := writeMetaUint(tx, m.metaBucket, totalBytesKey, total+charge); err != nil {
			return err
		}
		if isNew {
			return writeMetaUint(tx, m.metaBucket, bucketCountKey, buckets+1)
		}
		return nil
	})
	return id, err
}

// 拉取(最多 limit 条且本页总字节 ≤ maxBytes;分页由调用方控制)。
// 字节口径按存储记录长度 + 每条帧开销估算。至少返回第一条
// (单封上限 256KiB,正常不会超页预算;保证分页能推进、不卡死)。
// maxBytes ≤ 0 表示不按字节限流。
func (m *Mailbox) Fetch(to string, limit int, maxBytes int64) ([]MailboxItem, error) {
	var items []MailboxItem
	var pageBytes int64
	err := m.db.View(func(tx *bbolt.Tx) error {
		root := tx.Bucket(mailboxBucket)
		if root == nil {
			return nil
		}
		box := root.Bucket([]byte(to))
		if box == nil {
			return nil
		}
		c := box.Cursor()
		for k, v := c.First(); k != nil && len(items) < limit; k, v = c.Next() {
			itemBytes := int64(len(v)) + 24 // id/from/data 的 JSON 帧开销估算
			if maxBytes > 0 && len(items) > 0 && pageBytes+itemBytes > maxBytes {
				break // 本页截断,余下 ACK 后下一页再取
			}
			var rec mailRecord
			if err := json.Unmarshal(v, &rec); err != nil {
				continue
			}
			pageBytes += itemBytes
			items = append(items, MailboxItem{
				ID:   binary.BigEndian.Uint64(k),
				From: rec.From,
				Data: rec.Data,
			})
		}
		return nil
	})
	return items, err
}

// 确认删除(回收配额;总数增减在同一事务内完成,无竞争)。
// 桶删空时连桶删除,并扣回建桶时计入的固定开销与桶数。
func (m *Mailbox) Ack(to string, ids []uint64) error {
	return m.db.Update(func(tx *bbolt.Tx) error {
		root := tx.Bucket(mailboxBucket)
		if root == nil {
			return errors.New("no mailbox")
		}
		box := root.Bucket([]byte(to))
		if box == nil {
			return nil
		}
		var freed int64
		for _, id := range ids {
			var key [8]byte
			binary.BigEndian.PutUint64(key[:], id)
			if v := box.Get(key[:]); v != nil {
				freed += int64(len(v))
			}
			if err := box.Delete(key[:]); err != nil {
				return err
			}
		}
		// 空桶回收:扣回桶开销(即使本次 freed==0,如旧库遗留空桶,
		// recount 已为其计过开销,删桶必须对称扣回)。
		// 判空用 Cursor 而非 Stats().KeyN:Stats 遍历已落盘的页,
		// 看不见本事务内刚 Delete 的记录,旧版因此从未真正回收
		// 过删空的桶(桶与开销永久残留)。
		if k, _ := box.Cursor().First(); k == nil {
			buckets := m.bucketCountLocked(tx, root)
			if err := root.DeleteBucket([]byte(to)); err != nil {
				return err
			}
			freed += bucketOverheadBytes
			if err := writeMetaUint(tx, m.metaBucket, bucketCountKey, buckets-1); err != nil {
				return err
			}
		}
		if freed > 0 {
			total := m.readTotalLocked(tx) - freed
			if err := writeMetaUint(tx, m.metaBucket, totalBytesKey, total); err != nil {
				return err
			}
		}
		return nil
	})
}
