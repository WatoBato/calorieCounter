// Relay hands a meal photo from the app to the user's own Claude routine, and the answer back.
//
// The app signs in, uploads a meal and gets a ticket. It starts the routine itself and passes the ticket
// on, so this service never sees a Claude token. The routine reads the photo and saves its answer with the
// ticket. Photos go once there is an answer; everything goes after a day.
package main

import (
	"cmp"
	"context"
	"log"
	"net/http"
	"os"
	"os/signal"
	"strconv"
	"syscall"
	"time"
)

func main() {
	folder := cmp.Or(os.Getenv("DATA_FOLDER"), "data")
	accounts := cmp.Or(os.Getenv("ACCOUNTS_URL"), "https://accounts.transbay.dev")
	limit, err := strconv.ParseFloat(cmp.Or(os.Getenv("MONTHLY_BUDGET_DOLLARS"), "0.40"), 64)
	if err != nil {
		log.Fatal("MONTHLY_BUDGET_DOLLARS is not a number")
	}
	if err := os.MkdirAll(folder, 0o700); err != nil {
		log.Fatal(err)
	}
	s := &server{
		accounts: newVerifier(accounts, "transbay", cmp.Or(os.Getenv("ACCOUNTS_KEYS_URL"), accounts+"/.well-known/jwks.json")),
		store:    &store{folder: folder, now: time.Now},
		budget:   newBudget(folder, limit-refusalDollars),
		uploads:  make(chan struct{}, 3),
	}
	ctx, stop := signal.NotifyContext(context.Background(), syscall.SIGTERM, os.Interrupt)
	defer stop()
	for ctx.Err() == nil {
		s.budget.tick()
		if wait := s.budget.shutFor(); wait > 0 {
			log.Print("the month's money is spent; shut until the next one")
			select {
			case <-ctx.Done():
			case <-time.After(wait + time.Second):
			}
			continue
		}
		s.serve(ctx, ":"+cmp.Or(os.Getenv("PORT"), "8080"))
	}
}

// serve runs until ctx ends or the money is spent.
func (s *server) serve(ctx context.Context, address string) {
	ctx, stop := context.WithCancel(ctx)
	defer stop()
	web := &http.Server{
		Addr: address, Handler: s.routes(),
		ReadHeaderTimeout: 10 * time.Second, ReadTimeout: 60 * time.Second, WriteTimeout: 60 * time.Second, IdleTimeout: 30 * time.Second, MaxHeaderBytes: 16 << 10,
	}
	go func() {
		ticker := time.NewTicker(time.Minute)
		defer ticker.Stop()
		for minute := 0; ; minute++ {
			holdsMeals := s.store.clean()
			// Railway puts a service to sleep after ten minutes without outgoing traffic. A meal that nobody
			// picks up has to go after a day, so until then this keeps it awake.
			if holdsMeals && minute%5 == 0 {
				s.accounts.fetch(ctx)
			}
			select {
			case <-ctx.Done():
			case <-ticker.C:
				s.budget.tick()
				if s.budget.shutFor() == 0 {
					continue
				}
			}
			s.budget.tick()
			closing, cancel := context.WithTimeout(context.Background(), 10*time.Second)
			defer cancel()
			web.Shutdown(closing)
			return
		}
	}()
	log.Printf("listening on %s", address)
	if err := web.ListenAndServe(); err != http.ErrServerClosed {
		log.Fatal(err)
	}
}
