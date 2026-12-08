package storage

import (
	"bytes"
	"context"
	"fmt"
	"io"
	"net/http"
)

type Client struct {
	base   string
	key    string
	bucket string
	http   *http.Client
}

func New(url, key, bucket string) *Client {
	return &Client{base: url, key: key, bucket: bucket, http: &http.Client{}}
}

func (c *Client) Enabled() bool { return c.base != "" && c.key != "" }

func (c *Client) url(path string) string {
	return fmt.Sprintf("%s/storage/v1/object/%s/%s", c.base, c.bucket, path)
}

func (c *Client) auth(r *http.Request) {
	r.Header.Set("Authorization", "Bearer "+c.key)
	r.Header.Set("apikey", c.key)
}

func (c *Client) Upload(ctx context.Context, path, contentType string, body []byte) error {
	r, _ := http.NewRequestWithContext(ctx, http.MethodPost, c.url(path), bytes.NewReader(body))
	c.auth(r)
	r.Header.Set("Content-Type", contentType)
	r.Header.Set("x-upsert", "true")
	resp, err := c.http.Do(r)
	if err != nil {
		return err
	}
	defer resp.Body.Close()
	if resp.StatusCode >= 300 {
		return fmt.Errorf("storage upload %d", resp.StatusCode)
	}
	return nil
}

func (c *Client) Download(ctx context.Context, path string) ([]byte, error) {
	r, _ := http.NewRequestWithContext(ctx, http.MethodGet, c.url(path), nil)
	c.auth(r)
	resp, err := c.http.Do(r)
	if err != nil {
		return nil, err
	}
	defer resp.Body.Close()
	if resp.StatusCode >= 300 {
		return nil, fmt.Errorf("storage download %d", resp.StatusCode)
	}
	return io.ReadAll(resp.Body)
}

func (c *Client) Delete(ctx context.Context, path string) {
	r, _ := http.NewRequestWithContext(ctx, http.MethodDelete, c.url(path), nil)
	c.auth(r)
	if resp, err := c.http.Do(r); err == nil {
		resp.Body.Close()
	}
}
