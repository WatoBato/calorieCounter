package main

import (
	"bytes"
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/hmac"
	"crypto/rand"
	"crypto/sha256"
	"encoding/base64"
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"
)

var jpeg = append([]byte{0xFF, 0xD8, 0xFF, 0xE0}, bytes.Repeat([]byte{7}, 400)...)

type fixture struct {
	t      *testing.T
	key    *ecdsa.PrivateKey
	server *server
	web    http.Handler
	now    time.Time
	spent  time.Duration
}

func b64(data []byte) string { return base64.RawURLEncoding.EncodeToString(data) }

func newFixture(t *testing.T) *fixture {
	f := &fixture{t: t, now: time.Now()}
	f.key, _ = ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	point, _ := f.key.PublicKey.Bytes()
	accounts := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
		fmt.Fprintf(w, `{"keys":[{"kty":"EC","crv":"P-256","kid":"k1","x":%q,"y":%q}]}`, b64(point[1:33]), b64(point[33:]))
	}))
	t.Cleanup(accounts.Close)
	clock := func() time.Time { return f.now }
	folder := t.TempDir()
	budget := newBudget(folder, 0.40)
	budget.now = clock
	budget.usage = func() (time.Duration, int64, int64) { return f.spent, 20e6, 1e6 }
	budget.tick()
	verifier := newVerifier("https://accounts.test", "transbay", accounts.URL)
	verifier.now = clock
	f.server = &server{accounts: verifier, store: &store{folder: folder, now: clock}, budget: budget, uploads: make(chan struct{}, 3)}
	f.web = f.server.routes()
	return f
}

func (f *fixture) token(account string, change func(header, claims map[string]any)) string {
	header := map[string]any{"alg": "ES256", "kid": "k1", "typ": "JWT"}
	claims := map[string]any{"iss": "https://accounts.test", "aud": []string{"transbay"}, "sub": account, "exp": f.now.Add(time.Minute).Unix()}
	if change != nil {
		change(header, claims)
	}
	h, _ := json.Marshal(header)
	c, _ := json.Marshal(claims)
	signed := b64(h) + "." + b64(c)
	digest := sha256.Sum256([]byte(signed))
	r, s, _ := ecdsa.Sign(rand.Reader, f.key, digest[:])
	signature := make([]byte, 64)
	r.FillBytes(signature[:32])
	s.FillBytes(signature[32:])
	return signed + "." + b64(signature)
}

func (f *fixture) call(method, path, credential, body string) *httptest.ResponseRecorder {
	request := httptest.NewRequest(method, path, strings.NewReader(body))
	request.Header.Set("Authorization", credential)
	response := httptest.NewRecorder()
	f.web.ServeHTTP(response, request)
	return response
}

func upload(photo []byte) string {
	data, _ := json.Marshal(map[string]any{"task": map[string]string{"note": "from Delica"}, "photos": []map[string]any{{"mediaType": "image/jpeg", "data": photo}}})
	return string(data)
}

func (f *fixture) addMeal(account string) (id, ticket string) {
	response := f.call("POST", "/meals", "Bearer "+f.token(account, nil), upload(jpeg))
	if response.Code != http.StatusCreated {
		f.t.Fatalf("upload: %d %s", response.Code, response.Body)
	}
	var made struct{ ID, Ticket string }
	json.Unmarshal(response.Body.Bytes(), &made)
	return made.ID, made.Ticket
}

func (f *fixture) expect(status int, response *httptest.ResponseRecorder) {
	f.t.Helper()
	if response.Code != status {
		f.t.Fatalf("got %d, want %d: %s", response.Code, status, response.Body)
	}
}

func TestAMealGoesOutAndItsAnswerComesBack(t *testing.T) {
	f := newFixture(t)
	id, ticket := f.addMeal("ann")
	ann, pass := "Bearer "+f.token("ann", nil), "Ticket "+ticket
	if got := f.call("GET", "/meals/"+id, ann, "").Body.String(); !strings.Contains(got, `"waiting"`) {
		t.Fatal(got)
	}
	if got := f.call("GET", "/work/"+id, pass, "").Body.String(); !strings.Contains(got, "from Delica") || !strings.Contains(got, "/work/"+id+"/photos/0") {
		t.Fatal(got)
	}
	if got := f.call("GET", "/work/"+id+"/photos/0", pass, ""); !bytes.Equal(got.Body.Bytes(), jpeg) || got.Header().Get("Content-Type") != "image/jpeg" {
		t.Fatal("the photo changed on the way")
	}
	f.expect(400, f.call("PUT", "/work/"+id+"/answer", pass, "not json"))
	f.expect(204, f.call("PUT", "/work/"+id+"/answer", pass, `{"kcal":620}`))
	f.expect(409, f.call("PUT", "/work/"+id+"/answer", pass, `{"kcal":1}`))
	f.expect(410, f.call("GET", "/work/"+id+"/photos/0", pass, "")) // photos go once there is an answer
	if got := f.call("GET", "/meals/"+id, ann, "").Body.String(); !strings.Contains(got, `"answer":{"kcal":620}`) {
		t.Fatal(got)
	}
	f.expect(204, f.call("DELETE", "/meals/"+id, ann, ""))
	f.expect(404, f.call("GET", "/meals/"+id, ann, ""))
}

func TestNobodyElseGetsAMeal(t *testing.T) {
	f := newFixture(t)
	id, ticket := f.addMeal("ann")
	otherID, otherTicket := f.addMeal("bob")
	f.expect(404, f.call("GET", "/meals/"+id, "Bearer "+f.token("bob", nil), ""))
	f.expect(204, f.call("DELETE", "/meals/"+id, "Bearer "+f.token("bob", nil), "")) // says nothing, deletes nothing
	f.expect(200, f.call("GET", "/work/"+id, "Ticket "+ticket, ""))
	f.expect(404, f.call("GET", "/work/"+id, "Ticket "+otherTicket, ""))
	f.expect(404, f.call("GET", "/work/"+id, "Ticket ", ""))
	f.expect(404, f.call("PUT", "/work/"+otherID+"/answer", "Ticket "+ticket, "{}"))
	f.expect(401, f.call("GET", "/meals/"+id, "Ticket "+ticket, ""))
	f.expect(404, f.call("GET", "/work/..%2f..%2fbudget.json", "Ticket "+ticket, ""))
}

func TestBadTokensAreRefused(t *testing.T) {
	f := newFixture(t)
	good := f.token("ann", nil)
	parts := strings.Split(good, ".")
	mac := hmac.New(sha256.New, []byte("guess"))
	mac.Write([]byte("x"))
	bad := map[string]string{
		"none given":     "",
		"expired":        f.token("ann", func(_, c map[string]any) { c["exp"] = f.now.Add(-time.Minute).Unix() }),
		"no expiry":      f.token("ann", func(_, c map[string]any) { delete(c, "exp") }),
		"other issuer":   f.token("ann", func(_, c map[string]any) { c["iss"] = "https://evil.test" }),
		"other audience": f.token("ann", func(_, c map[string]any) { c["aud"] = "shop" }),
		"no account":     f.token("", nil),
		"alg none":       f.token("ann", func(h, _ map[string]any) { h["alg"] = "none" }),
		"alg hs256":      f.token("ann", func(h, _ map[string]any) { h["alg"] = "HS256" }),
		"unknown key":    f.token("ann", func(h, _ map[string]any) { h["kid"] = "k2" }),
		"changed claims": parts[0] + "." + b64([]byte(`{"iss":"https://accounts.test","aud":"transbay","sub":"bob","exp":9999999999}`)) + "." + parts[2],
		"no signature":   parts[0] + "." + parts[1] + ".",
	}
	for name, token := range bad {
		if got := f.call("POST", "/meals", "Bearer "+token, upload(jpeg)).Code; got != 401 {
			t.Errorf("%s: got %d", name, got)
		}
	}
	f.expect(201, f.call("POST", "/meals", "Bearer "+good, upload(jpeg)))
}

func TestUploadsAreChecked(t *testing.T) {
	f := newFixture(t)
	ann := "Bearer " + f.token("ann", nil)
	f.expect(400, f.call("POST", "/meals", ann, upload([]byte("<html>not a photo</html>"))))
	f.expect(400, f.call("POST", "/meals", ann, `{"photos":[]}`))
	f.expect(400, f.call("POST", "/meals", ann, `{`))
	f.expect(413, f.call("POST", "/meals", ann, upload(append(jpeg, make([]byte, 6<<20)...))))
}

func TestOneAccountCannotFillTheRelay(t *testing.T) {
	f := newFixture(t)
	for range maxOpenMeals {
		f.addMeal("ann")
	}
	refused := f.call("POST", "/meals", "Bearer "+f.token("ann", nil), upload(jpeg))
	f.expect(429, refused)
	if refused.Header().Get("Retry-After") == "" {
		t.Fatal("no time to wait given")
	}
	f.addMeal("bob")
	f.now = f.now.Add(keepFor + time.Minute) // a day later all of it is gone
	f.addMeal("ann")
	if left := len(f.server.store.sweep()); left != 1 {
		t.Fatalf("%d meals left", left)
	}
}

func TestWorkStopsWhenTheMoneyIsSpent(t *testing.T) {
	f := newFixture(t)
	f.now = time.Date(2027, 1, 30, 12, 0, 0, 0, time.UTC)
	f.server.budget.tick()
	id, ticket := f.addMeal("ann")
	// Twenty dollars a CPU month: 40 cents is 0.02 of a month, 51,840 seconds.
	f.spent = 51_000 * time.Second
	f.now = f.now.Add(time.Minute)
	f.server.budget.tick()
	f.expect(200, f.call("GET", "/work/"+id, "Ticket "+ticket, ""))
	f.spent = 52_000 * time.Second
	f.now = f.now.Add(time.Minute)
	f.server.budget.tick()
	refused := f.call("GET", "/work/"+id, "Ticket "+ticket, "")
	f.expect(429, refused)
	f.expect(200, f.call("GET", "/health", "", ""))
	// It remembers after a restart, and starts afresh on the first of the month.
	again := newBudget(f.server.store.folder, 0.40)
	again.now = func() time.Time { return f.now }
	if ok, reset := again.left(); ok || reset != time.Date(2027, 2, 1, 0, 0, 0, 0, time.UTC) {
		t.Fatal(ok, reset)
	}
	f.now = time.Date(2027, 2, 1, 0, 1, 0, 0, time.UTC)
	if ok, _ := again.left(); !ok {
		t.Fatal("still closed in the new month")
	}
}

func TestSleepIsNotBilled(t *testing.T) {
	f := newFixture(t)
	before := f.server.budget.Dollars
	f.now = f.now.Add(8 * time.Hour)
	f.server.budget.tick()
	// At most two minutes of 20 MB: 120 x 0.02 GB x 10 / 2,592,000 = $0.0000093.
	if f.now.UTC().Month() == f.now.Add(-8*time.Hour).UTC().Month() && f.server.budget.Dollars-before > 0.00001 {
		t.Fatal(f.server.budget.Dollars - before)
	}
}

func photoOf(bytes int) []byte { return append(append([]byte{}, jpeg...), make([]byte, bytes)...) }

func TestOneAccountCannotTakeTheSpaceOrTheTrafficOfOthers(t *testing.T) {
	f := newFixture(t)
	ann, bob := "Bearer "+f.token("ann", nil), "Bearer "+f.token("bob", nil)
	refused := 0
	for range 24 {
		if f.call("POST", "/meals", ann, upload(photoOf(4<<20))).Code == 429 {
			refused++
		}
	}
	if refused < 14 {
		t.Fatalf("only %d of 24 refused", refused)
	}
	response := f.call("POST", "/meals", bob, upload(photoOf(4<<20)))
	f.expect(201, response)
	var made struct{ ID, Ticket string }
	json.Unmarshal(response.Body.Bytes(), &made)
	seen := 0
	for f.call("GET", "/work/"+made.ID+"/photos/0", "Ticket "+made.Ticket, "").Code == 200 {
		if seen++; seen > 40 {
			t.Fatal("no end to the downloads")
		}
	}
	f.expect(429, f.call("GET", "/meals/"+made.ID, bob, ""))
	f.addMeal("cat")
	f.now = f.now.Add(24 * time.Hour)
	f.addMeal("bob") // the next day it is fine again
}

func TestDeletedMealsCountTowardsTheDay(t *testing.T) {
	f := newFixture(t)
	f.now = time.Date(2027, 1, 5, 9, 0, 0, 0, time.UTC)
	f.server.budget.tick()
	for range maxMealsPerDay {
		id, _ := f.addMeal("ann")
		f.expect(204, f.call("DELETE", "/meals/"+id, "Bearer "+f.token("ann", nil), ""))
	}
	f.expect(429, f.call("POST", "/meals", "Bearer "+f.token("ann", nil), upload(jpeg)))
}

func TestOldMealsGoWithoutANewUpload(t *testing.T) {
	f := newFixture(t)
	f.addMeal("ann")
	if !f.server.store.clean() {
		t.Fatal("a fresh meal went")
	}
	f.now = f.now.Add(keepFor + time.Minute)
	if f.server.store.clean() {
		t.Fatal("an old meal stayed")
	}
}

func TestAFailedKeyFetchIsNotABadSignIn(t *testing.T) {
	f := newFixture(t)
	good := f.server.accounts.keysURL
	f.server.accounts.keysURL = "http://127.0.0.1:1"
	for range 2 {
		f.expect(502, f.call("GET", "/meals/x", "Bearer "+f.token("ann", nil), ""))
	}
	f.server.accounts.keysURL = good
	f.now = f.now.Add(31 * time.Second)
	f.expect(404, f.call("GET", "/meals/x", "Bearer "+f.token("ann", nil), ""))
}

func TestItShutsWhenRefusalsHaveUsedTheirShareToo(t *testing.T) {
	f := newFixture(t)
	f.now = time.Date(2027, 1, 30, 12, 0, 0, 0, time.UTC)
	f.server.budget.tick()
	step := func(cpu time.Duration) time.Duration {
		f.spent, f.now = cpu, f.now.Add(time.Minute)
		f.server.budget.tick()
		return f.server.budget.shutFor()
	}
	if step(52_000*time.Second) != 0 { // 40 cents: it still says no politely
		t.Fatal("shut too early")
	}
	if wait := step(59_000 * time.Second); wait < 35*time.Hour || wait > 36*time.Hour {
		t.Fatal(wait)
	}
}
