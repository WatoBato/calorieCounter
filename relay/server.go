package main

import (
	"encoding/json"
	"errors"
	"io"
	"log"
	"net/http"
	"os"
	"slices"
	"strconv"
	"strings"
	"sync"
	"time"
)

const (
	maxUploadBytes = 6 << 20 // photos as base64 plus the task
	maxTaskBytes   = 64 << 10
	maxAnswerBytes = 128 << 10
	maxSentPerDay  = 60 << 20 // per account
)

type server struct {
	accounts *verifier
	store    *store
	budget   *budget
	uploads  chan struct{} // one slot per upload held in memory
	sending  sync.Map      // accounts with an upload on its way
	traffic  traffic
}

// traffic adds up what each account was sent today.
type traffic struct {
	mu   sync.Mutex
	day  string
	sent map[string]int64
}

func (t *traffic) add(account, day string, bytes int64) int64 {
	t.mu.Lock()
	defer t.mu.Unlock()
	if day != t.day {
		t.day, t.sent = day, map[string]int64{}
	}
	t.sent[account] += bytes
	return t.sent[account]
}

func (s *server) routes() http.Handler {
	mux := http.NewServeMux()
	mux.HandleFunc("GET /health", func(w http.ResponseWriter, _ *http.Request) {
		reply(w, http.StatusOK, map[string]string{"status": "ok"})
	})
	// For the app, signed in.
	mux.HandleFunc("POST /meals", s.signedIn(s.addMeal))
	mux.HandleFunc("GET /meals/{id}", s.signedIn(s.readMeal))
	mux.HandleFunc("DELETE /meals/{id}", s.signedIn(s.deleteMeal))
	// For one routine run, with the meal's ticket.
	mux.HandleFunc("GET /work/{id}", s.withTicket(s.readWork))
	mux.HandleFunc("GET /work/{id}/photos/{number}", s.withTicket(s.readPhoto))
	mux.HandleFunc("PUT /work/{id}/answer", s.withTicket(s.saveAnswer))
	return s.counted(mux)
}

func reply(w http.ResponseWriter, status int, body any) {
	w.Header().Set("Content-Type", "application/json")
	w.Header().Set("Cache-Control", "no-store")
	w.WriteHeader(status)
	json.NewEncoder(w).Encode(body)
}

func fail(w http.ResponseWriter, status int, message string) {
	reply(w, status, map[string]string{"error": message})
}

type countingWriter struct {
	http.ResponseWriter
	bytes int64
}

func (w *countingWriter) Write(data []byte) (int, error) {
	n, err := w.ResponseWriter.Write(data)
	w.bytes += int64(n)
	return n, err
}

// counted books traffic and stops all but the health check once the month's money is spent.
func (s *server) counted(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		counter := &countingWriter{ResponseWriter: w}
		defer func() { s.budget.sent(counter.bytes + 500) }() // 500 for the headers
		if ok, reset := s.budget.left(); !ok && r.URL.Path != "/health" {
			counter.Header().Set("Retry-After", strconv.Itoa(int(time.Until(reset).Seconds())+1))
			fail(counter, http.StatusTooManyRequests, "The relay has used up this month's budget.")
			return
		}
		next.ServeHTTP(counter, r)
	})
}

// metered holds one account to its share of the traffic, so that it can't spend everyone's month.
func (s *server) metered(w http.ResponseWriter, account string, next func(http.ResponseWriter)) {
	day := s.store.now().UTC().Format(time.DateOnly)
	if s.traffic.add(account, day, 0) > maxSentPerDay {
		w.Header().Set("Retry-After", "3600")
		fail(w, http.StatusTooManyRequests, "Too much traffic for one day.")
		return
	}
	counter := &countingWriter{ResponseWriter: w}
	next(counter)
	s.traffic.add(account, day, counter.bytes)
}

func credential(r *http.Request, scheme string) string {
	kind, value, _ := strings.Cut(r.Header.Get("Authorization"), " ")
	if !strings.EqualFold(kind, scheme) {
		return ""
	}
	return strings.TrimSpace(value)
}

func (s *server) signedIn(next func(http.ResponseWriter, *http.Request, string)) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		account, err := s.accounts.accountID(r.Context(), credential(r, "Bearer"))
		if errors.Is(err, errToken) {
			fail(w, http.StatusUnauthorized, "Sign in again.")
			return
		}
		if err != nil {
			log.Printf("sign-in check: %v", err)
			fail(w, http.StatusBadGateway, "The accounts service did not answer.")
			return
		}
		s.metered(w, account, func(w http.ResponseWriter) { next(w, r, account) })
	}
}

func (s *server) withTicket(next func(http.ResponseWriter, *http.Request, meal)) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		found, err := s.store.forTicket(r.PathValue("id"), credential(r, "Ticket"))
		if err != nil {
			fail(w, http.StatusNotFound, "No such meal, or the ticket is wrong.")
			return
		}
		s.metered(w, found.Account, func(w http.ResponseWriter) { next(w, r, found) })
	}
}

func (s *server) addMeal(w http.ResponseWriter, r *http.Request, account string) {
	if _, isBusy := s.sending.LoadOrStore(account, true); isBusy {
		w.Header().Set("Retry-After", "5")
		fail(w, http.StatusServiceUnavailable, "One meal at a time.")
		return
	}
	defer s.sending.Delete(account)
	select {
	case s.uploads <- struct{}{}:
		defer func() { <-s.uploads }()
	default:
		w.Header().Set("Retry-After", "5")
		fail(w, http.StatusServiceUnavailable, "Busy. Try again in a few seconds.")
		return
	}
	var body struct {
		Task   json.RawMessage `json:"task"`
		Photos []photo         `json:"photos"`
	}
	if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, maxUploadBytes)).Decode(&body); err != nil {
		var tooBig *http.MaxBytesError
		if errors.As(err, &tooBig) {
			fail(w, http.StatusRequestEntityTooLarge, "The photos are too big. Send 6 MB at most.")
		} else {
			fail(w, http.StatusBadRequest, "That is not valid JSON.")
		}
		return
	}
	isPhoto := func(p photo) bool {
		return slices.Contains([]string{"image/jpeg", "image/png", "image/webp"}, p.MediaType) && http.DetectContentType(p.Data) == p.MediaType
	}
	if len(body.Task) == 0 || len(body.Task) > maxTaskBytes || len(body.Photos) > maxPhotos || slices.ContainsFunc(body.Photos, func(p photo) bool { return !isPhoto(p) }) {
		fail(w, http.StatusBadRequest, "Send a task, and at most 4 JPEG, PNG or WebP photos.")
		return
	}
	added, ticket, err := s.store.add(account, body.Task, body.Photos)
	if errors.Is(err, errTooMany) {
		w.Header().Set("Retry-After", "3600")
		fail(w, http.StatusTooManyRequests, "Too many meals for one day.")
		return
	}
	if err != nil {
		log.Printf("store: %v", err)
		fail(w, http.StatusInternalServerError, "The meal could not be stored.")
		return
	}
	reply(w, http.StatusCreated, map[string]any{"id": added.ID, "ticket": ticket, "expiresAt": added.CreatedAt.Add(keepFor)})
}

func (s *server) readMeal(w http.ResponseWriter, r *http.Request, account string) {
	found, err := s.store.forAccount(r.PathValue("id"), account)
	if err != nil {
		fail(w, http.StatusNotFound, "No such meal.")
		return
	}
	answer, err := s.store.answer(found.ID)
	if errors.Is(err, os.ErrNotExist) {
		reply(w, http.StatusOK, map[string]string{"state": "waiting"})
		return
	}
	reply(w, http.StatusOK, map[string]any{"state": "done", "answer": json.RawMessage(answer)})
}

func (s *server) deleteMeal(w http.ResponseWriter, r *http.Request, account string) {
	if found, err := s.store.forAccount(r.PathValue("id"), account); err == nil {
		s.store.remove(found.ID)
	}
	w.WriteHeader(http.StatusNoContent)
}

func (s *server) readWork(w http.ResponseWriter, _ *http.Request, found meal) {
	photos := make([]map[string]string, len(found.MediaTypes))
	for index, mediaType := range found.MediaTypes {
		photos[index] = map[string]string{"path": "/work/" + found.ID + "/photos/" + strconv.Itoa(index), "mediaType": mediaType}
	}
	reply(w, http.StatusOK, map[string]any{"task": found.Task, "photos": photos})
}

func (s *server) readPhoto(w http.ResponseWriter, r *http.Request, found meal) {
	number, err := strconv.Atoi(r.PathValue("number"))
	if err != nil || number < 0 || number >= len(found.MediaTypes) {
		fail(w, http.StatusNotFound, "No such photo.")
		return
	}
	file, err := os.Open(s.store.path(found.ID, "photo"+strconv.Itoa(number)))
	if err != nil {
		fail(w, http.StatusGone, "The meal is answered, so its photos are gone.")
		return
	}
	defer file.Close()
	w.Header().Set("Content-Type", found.MediaTypes[number])
	w.Header().Set("Cache-Control", "no-store")
	io.Copy(w, file)
}

func (s *server) saveAnswer(w http.ResponseWriter, r *http.Request, found meal) {
	answer, err := io.ReadAll(http.MaxBytesReader(w, r.Body, maxAnswerBytes))
	if err != nil || !json.Valid(answer) {
		fail(w, http.StatusBadRequest, "Send the answer as JSON, 128 KB at most.")
		return
	}
	switch err := s.store.finish(found, answer); {
	case errors.Is(err, errAnswered):
		fail(w, http.StatusConflict, "This meal already has an answer.")
	case err != nil:
		log.Printf("answer: %v", err)
		fail(w, http.StatusInternalServerError, "The answer could not be stored.")
	default:
		w.WriteHeader(http.StatusNoContent)
	}
}
