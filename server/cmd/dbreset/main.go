package main

import (
	"context"
	"log"
	"os"

	"smcp/server/internal/config"
	"smcp/server/internal/store"
)

func main() {
	cfg := config.Load()
	if cfg.DatabaseURL == "" {
		log.Fatal("DATABASE_URL not set")
	}
	st, err := store.New(context.Background(), cfg.DatabaseURL)
	if err != nil {
		log.Fatalf("db: %v", err)
	}
	defer st.Close()
	path := "db/reset.sql"
	if len(os.Args) > 1 {
		path = os.Args[1]
	}
	sql, err := os.ReadFile(path)
	if err != nil {
		log.Fatalf("read: %v", err)
	}
	c, err := st.Pool.Acquire(context.Background())
	if err != nil {
		log.Fatalf("acquire: %v", err)
	}
	defer c.Release()
	if _, err := c.Conn().PgConn().Exec(context.Background(), string(sql)).ReadAll(); err != nil {
		log.Fatalf("reset failed: %v", err)
	}
	log.Printf("executed %s", path)
}
