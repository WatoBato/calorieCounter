package main

import (
	"context"
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/sha256"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"math/big"
	"net/http"
	"slices"
	"strings"
	"sync"
	"time"
)

// verifier checks sign-in tokens from the accounts service: ES256 only, signed by one of its
// published keys, for the right issuer and audience, and not expired.
type verifier struct {
	issuer, audience, keysURL string
	client                    *http.Client
	now                       func() time.Time

	mu        sync.Mutex
	keys      map[string]*ecdsa.PublicKey
	fetchedAt time.Time
	triedAt   time.Time
}

var errToken = errors.New("sign in again")

func newVerifier(issuer, audience, keysURL string) *verifier {
	return &verifier{issuer: issuer, audience: audience, keysURL: keysURL, client: &http.Client{Timeout: 5 * time.Second}, now: time.Now}
}

type audienceList []string

func (a *audienceList) UnmarshalJSON(data []byte) error {
	var one string
	if json.Unmarshal(data, &one) == nil {
		*a = audienceList{one}
		return nil
	}
	return json.Unmarshal(data, (*[]string)(a))
}

// accountID returns the account a token belongs to.
func (v *verifier) accountID(ctx context.Context, token string) (string, error) {
	parts := strings.Split(token, ".")
	if len(parts) != 3 || len(token) > 4096 {
		return "", errToken
	}
	var header struct{ Alg, Kid string }
	var claims struct {
		Iss, Sub string
		Aud      audienceList
		Exp      float64
		Nbf      float64
	}
	signature, err := base64.RawURLEncoding.DecodeString(parts[2])
	if err != nil || len(signature) != 64 || decodePart(parts[0], &header) != nil || decodePart(parts[1], &claims) != nil {
		return "", errToken
	}
	if header.Alg != "ES256" || header.Kid == "" {
		return "", errToken
	}
	key, err := v.key(ctx, header.Kid)
	if err != nil {
		return "", err
	}
	digest := sha256.Sum256([]byte(parts[0] + "." + parts[1]))
	if !ecdsa.Verify(key, digest[:], new(big.Int).SetBytes(signature[:32]), new(big.Int).SetBytes(signature[32:])) {
		return "", errToken
	}
	const leeway = 30
	now := float64(v.now().Unix())
	if claims.Iss != v.issuer || !slices.Contains(claims.Aud, v.audience) || claims.Sub == "" || claims.Exp < now-leeway || claims.Nbf > now+leeway {
		return "", errToken
	}
	return claims.Sub, nil
}

func decodePart(part string, into any) error {
	data, err := base64.RawURLEncoding.DecodeString(part)
	if err != nil {
		return err
	}
	return json.Unmarshal(data, into)
}

// key keeps the published keys for an hour. An unknown key id causes a new fetch, at most every 30 seconds.
func (v *verifier) key(ctx context.Context, id string) (*ecdsa.PublicKey, error) {
	v.mu.Lock()
	defer v.mu.Unlock()
	now := v.now()
	key, known := v.keys[id]
	if known && now.Sub(v.fetchedAt) < time.Hour {
		return key, nil
	}
	if now.Sub(v.triedAt) >= 30*time.Second {
		v.triedAt = now
		// Not cut short when this caller hangs up: the others need the keys too.
		if keys, err := v.fetch(context.WithoutCancel(ctx)); err == nil {
			v.keys, v.fetchedAt = keys, now
			key, known = keys[id]
		} else if !known {
			return nil, fmt.Errorf("accounts service: %w", err)
		}
	}
	if !known && v.fetchedAt.Before(v.triedAt) {
		return nil, errors.New("accounts service: no keys yet")
	}
	if !known {
		return nil, errToken
	}
	return key, nil
}

func (v *verifier) fetch(ctx context.Context) (map[string]*ecdsa.PublicKey, error) {
	request, err := http.NewRequestWithContext(ctx, http.MethodGet, v.keysURL, nil)
	if err != nil {
		return nil, err
	}
	response, err := v.client.Do(request)
	if err != nil {
		return nil, err
	}
	defer response.Body.Close()
	if response.StatusCode != http.StatusOK {
		return nil, fmt.Errorf("status %d", response.StatusCode)
	}
	var set struct {
		Keys []struct{ Kty, Crv, Kid, X, Y string }
	}
	if err := json.NewDecoder(io.LimitReader(response.Body, 64<<10)).Decode(&set); err != nil {
		return nil, err
	}
	keys := map[string]*ecdsa.PublicKey{}
	for _, entry := range set.Keys {
		x, errX := base64.RawURLEncoding.DecodeString(entry.X)
		y, errY := base64.RawURLEncoding.DecodeString(entry.Y)
		if entry.Kty != "EC" || entry.Crv != "P-256" || errX != nil || errY != nil || len(x) != 32 || len(y) != 32 {
			continue
		}
		// ParseUncompressedPublicKey refuses points that are not on the curve.
		key, err := ecdsa.ParseUncompressedPublicKey(elliptic.P256(), slices.Concat([]byte{4}, x, y))
		if err == nil {
			keys[entry.Kid] = key
		}
	}
	if len(keys) == 0 {
		return nil, errors.New("no usable keys")
	}
	return keys, nil
}
