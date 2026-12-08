package config

import (
	"bufio"
	"os"
	"strings"
)

type Config struct {
	DatabaseURL   string
	Port          string
	APIKey        string
	AdminPhone    string
	SupabaseURL   string
	SupabaseKey   string
	StorageBucket string
	MigrationsDir string
}

func Load() Config {
	loadDotenv(".env")
	return Config{
		DatabaseURL: os.Getenv("DATABASE_URL"),
		Port:        getenv("PORT", "8080"),
		APIKey:      os.Getenv("API_KEY"),
		AdminPhone:    getenv("ADMIN_PHONE", "8797073498"),
		SupabaseURL:   strings.TrimRight(os.Getenv("SUPABASE_URL"), "/"),
		SupabaseKey:   os.Getenv("SUPABASE_SERVICE_KEY"),
		StorageBucket: getenv("STORAGE_BUCKET", "smcp"),
		MigrationsDir: getenv("MIGRATIONS_DIR", "db/migrations"),
	}
}

func getenv(k, d string) string {
	if v := os.Getenv(k); v != "" {
		return v
	}
	return d
}

func loadDotenv(path string) {
	f, err := os.Open(path)
	if err != nil {
		return
	}
	defer f.Close()
	s := bufio.NewScanner(f)
	for s.Scan() {
		line := strings.TrimSpace(s.Text())
		if line == "" || strings.HasPrefix(line, "#") || !strings.Contains(line, "=") {
			continue
		}
		k, v, _ := strings.Cut(line, "=")
		if os.Getenv(strings.TrimSpace(k)) == "" {
			os.Setenv(strings.TrimSpace(k), strings.TrimSpace(v))
		}
	}
}
