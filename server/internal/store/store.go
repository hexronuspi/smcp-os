package store

import (
	"context"

	"github.com/jackc/pgx/v5/pgxpool"
)

type Store struct {
	Pool *pgxpool.Pool
}

func New(ctx context.Context, url string) (*Store, error) {
	pool, err := pgxpool.New(ctx, url)
	if err != nil {
		return nil, err
	}
	if err := pool.Ping(ctx); err != nil {
		pool.Close()
		return nil, err
	}
	return &Store{Pool: pool}, nil
}

func (s *Store) Close() { s.Pool.Close() }

func (s *Store) Connected(ctx context.Context, a, b string) bool {
	var ok bool
	s.Pool.QueryRow(ctx, `select exists(select 1 from contact_requests where status='accepted'
		and ((requester=$1::uuid and target=$2::uuid) or (requester=$2::uuid and target=$1::uuid)))
		or exists(select 1 from users where id in ($1::uuid,$2::uuid) and is_admin)`, a, b).Scan(&ok)
	return ok
}
