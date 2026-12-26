package nines

import (
	"crypto/aes"
	"crypto/cipher"
	"crypto/hmac"
	"crypto/rand"
	"crypto/sha256"
	"errors"
)

// MasterKey wraps each person's data key. Several can be live while rotating.
type MasterKey struct {
	ID  byte
	Key []byte
}

func seal(key, plain []byte, about string) []byte {
	g := gcm(key)
	nonce := make([]byte, g.NonceSize())
	rand.Read(nonce)
	return g.Seal(nonce, nonce, plain, []byte(about))
}

func open(key, box []byte, about string) ([]byte, error) {
	g := gcm(key)
	if len(box) < g.NonceSize() {
		return nil, errors.New("too short to be encrypted")
	}
	return g.Open(nil, box[:g.NonceSize()], box[g.NonceSize():], []byte(about))
}

func gcm(key []byte) cipher.AEAD {
	b, err := aes.NewCipher(key)
	if err != nil {
		panic(err) // keys are checked at startup
	}
	g, err := cipher.NewGCM(b)
	if err != nil {
		panic(err)
	}
	return g
}

// wrap encrypts with the newest master key and notes which one it was.
func (c Config) wrap(plain []byte, about string) []byte {
	k := c.MasterKeys[0]
	return append([]byte{k.ID}, seal(k.Key, plain, about)...)
}

func (c Config) unwrap(box []byte, about string) ([]byte, error) {
	if len(box) > 0 {
		for _, k := range c.MasterKeys {
			if k.ID == box[0] {
				return open(k.Key, box[1:], about)
			}
		}
	}
	return nil, errors.New("no master key for this")
}

func hash(s string) []byte { h := sha256.Sum256([]byte(s)); return h[:] }

// keyed is a hash nobody without this server's key can recompute. It uses the oldest key, so rotating keeps it stable
// as long as the oldest key stays in the list.
func (c Config) keyed(purpose, s string) []byte {
	m := hmac.New(sha256.New, c.MasterKeys[len(c.MasterKeys)-1].Key)
	m.Write([]byte(purpose + "\x00" + s))
	return m.Sum(nil)
}

// owner ties a sign-in to an account.
func (c Config) owner(session []byte, uid string) []byte {
	return c.keyed("owner", string(session)+uid)
}

func randomBytes(n int) []byte { b := make([]byte, n); rand.Read(b); return b }
