package main

import (
	"crypto/rand"
	"crypto/sha256"
	"crypto/subtle"
	"encoding/hex"
	"encoding/json"
	"errors"
	"os"
	"path/filepath"
	"regexp"
	"strconv"
	"sync"
	"time"
)

const (
	keepFor        = 24 * time.Hour
	maxPhotos      = 4
	maxOpenMeals   = 40        // per account
	maxMealsPerDay = 80        // per account
	maxOwnBytes    = 30 << 20  // per account
	maxStoredBytes = 100 << 20 // for everyone together
)

var (
	errNotFound = errors.New("not found")
	errTooMany  = errors.New("too many meals are waiting")
	errAnswered = errors.New("already answered")
	idPattern   = regexp.MustCompile(`^[0-9a-f]{32}$`)
)

type photo struct {
	MediaType string `json:"mediaType"`
	Data      []byte `json:"data,omitempty"`
}

// meal is what the relay keeps about one meal, beside its photos and its answer.
type meal struct {
	ID         string          `json:"id"`
	Account    string          `json:"account"`
	TicketHash string          `json:"ticketHash"`
	Task       json.RawMessage `json:"task"`
	MediaTypes []string        `json:"mediaTypes"`
	CreatedAt  time.Time       `json:"createdAt"`
}

// store keeps meals as files, one folder each, so that they outlive a sleeping container.
type store struct {
	mu     sync.Mutex
	folder string
	now    func() time.Time
	day    string
	sent   map[string]int // uploads by account on that day, deleted ones too
}

func randomHex(bytes int) string {
	data := make([]byte, bytes)
	rand.Read(data)
	return hex.EncodeToString(data)
}

func hash(text string) string {
	sum := sha256.Sum256([]byte(text))
	return hex.EncodeToString(sum[:])
}

func (s *store) path(id string, name ...string) string {
	return filepath.Join(append([]string{s.folder, "meals", id}, name...)...)
}

// add stores a meal and returns the ticket that lets one routine run read and answer it.
func (s *store) add(account string, task json.RawMessage, photos []photo) (meal, string, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	if day := s.now().UTC().Format(time.DateOnly); day != s.day {
		s.day, s.sent = day, map[string]int{}
	}
	open, today, own, bytes := 0, 0, int64(0), int64(0)
	for _, other := range s.sweep() {
		size := s.size(other.ID)
		bytes += size
		if other.Account == account {
			today++
			own += size
			if _, err := os.Stat(s.path(other.ID, "answer.json")); err != nil {
				open++
			}
		}
	}
	if open >= maxOpenMeals || max(today, s.sent[account]) >= maxMealsPerDay || own >= maxOwnBytes || bytes >= maxStoredBytes {
		return meal{}, "", errTooMany
	}
	ticket := randomHex(32)
	added := meal{ID: randomHex(16), Account: account, TicketHash: hash(ticket), Task: task, CreatedAt: s.now().UTC()}
	if err := os.MkdirAll(s.path(added.ID), 0o700); err != nil {
		return meal{}, "", err
	}
	for index, picture := range photos {
		added.MediaTypes = append(added.MediaTypes, picture.MediaType)
		if err := os.WriteFile(s.path(added.ID, "photo"+strconv.Itoa(index)), picture.Data, 0o600); err != nil {
			os.RemoveAll(s.path(added.ID))
			return meal{}, "", err
		}
	}
	data, _ := json.Marshal(added)
	if err := os.WriteFile(s.path(added.ID, "meal.json"), data, 0o600); err != nil {
		os.RemoveAll(s.path(added.ID))
		return meal{}, "", err
	}
	s.sent[account]++
	return added, ticket, nil
}

func (s *store) read(id string) (meal, error) {
	var found meal
	if !idPattern.MatchString(id) {
		return found, errNotFound
	}
	data, err := os.ReadFile(s.path(id, "meal.json"))
	if err != nil || json.Unmarshal(data, &found) != nil || s.now().Sub(found.CreatedAt) > keepFor {
		return meal{}, errNotFound
	}
	return found, nil
}

func (s *store) forAccount(id, account string) (meal, error) {
	found, err := s.read(id)
	if err != nil || found.Account != account {
		return meal{}, errNotFound
	}
	return found, nil
}

func (s *store) forTicket(id, ticket string) (meal, error) {
	found, err := s.read(id)
	if err != nil || subtle.ConstantTimeCompare([]byte(found.TicketHash), []byte(hash(ticket))) != 1 {
		return meal{}, errNotFound
	}
	return found, nil
}

func (s *store) answer(id string) ([]byte, error) { return os.ReadFile(s.path(id, "answer.json")) }

// finish keeps the answer and drops the photos, which nobody needs any more. The first answer stands.
func (s *store) finish(found meal, answer []byte) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	if _, err := os.Stat(s.path(found.ID, "answer.json")); err == nil {
		return errAnswered
	}
	draft := s.path(found.ID, "answer.draft")
	if err := os.WriteFile(draft, answer, 0o600); err != nil {
		return err
	}
	if err := os.Rename(draft, s.path(found.ID, "answer.json")); err != nil {
		return err
	}
	for index := range found.MediaTypes {
		os.Remove(s.path(found.ID, "photo"+strconv.Itoa(index)))
	}
	return nil
}

func (s *store) remove(id string) {
	s.mu.Lock()
	defer s.mu.Unlock()
	os.RemoveAll(s.path(id))
}

// clean deletes what is older than a day and says whether any meal is left.
func (s *store) clean() bool {
	s.mu.Lock()
	defer s.mu.Unlock()
	return len(s.sweep()) > 0
}

// sweep deletes what is older than a day and returns the rest.
func (s *store) sweep() []meal {
	folders, _ := os.ReadDir(filepath.Join(s.folder, "meals"))
	var kept []meal
	for _, entry := range folders {
		if found, err := s.read(entry.Name()); err == nil {
			kept = append(kept, found)
		} else {
			os.RemoveAll(filepath.Join(s.folder, "meals", entry.Name()))
		}
	}
	return kept
}

func (s *store) size(id string) int64 {
	files, _ := os.ReadDir(s.path(id))
	total := int64(0)
	for _, file := range files {
		if info, err := file.Info(); err == nil {
			total += info.Size()
		}
	}
	return total
}
