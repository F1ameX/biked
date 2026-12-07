package shared

import (
	"crypto/hmac"
	"crypto/sha256"
	"encoding/base64"
	"encoding/json"
	"errors"
	"github.com/google/uuid"
	"net/url"
	"os"
	"strings"
	"time"
)

type Grant struct {
	ID, Method, MIME string
	Size, Expires    int64
}

func (g Grant) URL() (string, error) {
	secret := os.Getenv("MEDIA_SIGNING_KEY")
	if len(secret) < 32 {
		return "", errors.New("MEDIA_SIGNING_KEY requires 32 characters")
	}
	raw, _ := json.Marshal(g)
	payload := base64.RawURLEncoding.EncodeToString(raw)
	mac := hmac.New(sha256.New, []byte(secret))
	mac.Write([]byte(payload))
	base := strings.TrimRight(os.Getenv("PUBLIC_URL"), "/")
	if base == "" {
		return "", errors.New("PUBLIC_URL is required")
	}
	return base + "/objects/" + g.ID + "?grant=" + url.QueryEscape(payload+"."+base64.RawURLEncoding.EncodeToString(mac.Sum(nil))), nil
}
func CheckGrant(id, method, encoded string) (Grant, bool) {
	var g Grant
	parts := strings.Split(encoded, ".")
	secret := os.Getenv("MEDIA_SIGNING_KEY")
	if len(parts) != 2 || len(secret) < 32 {
		return g, false
	}
	mac := hmac.New(sha256.New, []byte(secret))
	mac.Write([]byte(parts[0]))
	sig, e := base64.RawURLEncoding.DecodeString(parts[1])
	if e != nil || !hmac.Equal(mac.Sum(nil), sig) {
		return g, false
	}
	raw, e := base64.RawURLEncoding.DecodeString(parts[0])
	if e != nil || json.Unmarshal(raw, &g) != nil {
		return g, false
	}
	_, e = uuid.Parse(id)
	return g, e == nil && id == g.ID && method == g.Method && time.Now().Unix() < g.Expires
}
