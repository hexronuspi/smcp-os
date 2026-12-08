package main

import (
	"context"
	"log"
	"net/http"

	"smcp/server/internal/api"
	"smcp/server/internal/auth"
	"smcp/server/internal/config"
	"smcp/server/internal/hub"
	"smcp/server/internal/migrate"
	"smcp/server/internal/ratelimit"
	"smcp/server/internal/store"
)

func main() {
	cfg := config.Load()
	if cfg.DatabaseURL == "" {
		log.Fatal("DATABASE_URL is not set in server/.env")
	}
	if cfg.APIKey == "" {
		log.Fatal("API_KEY is not set in server/.env")
	}
	st, err := store.New(context.Background(), cfg.DatabaseURL)
	if err != nil {
		log.Fatalf("database: %v", err)
	}
	defer st.Close()

	if err := migrate.Run(context.Background(), st.Pool, cfg.MigrationsDir); err != nil {
		log.Fatalf("migrations: %v", err)
	}
	log.Printf("migrations applied from %s", cfg.MigrationsDir)

	rl := ratelimit.New()
	a := auth.New(st, rl, cfg.AdminPhone)
	h := hub.New(st, a.ResolveToken)

	log.Printf("SMCP server listening on :%s", cfg.Port)
	log.Fatal(http.ListenAndServe(":"+cfg.Port, api.Router(cfg, st, rl, a, h)))
}
