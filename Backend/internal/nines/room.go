package nines

import (
	"errors"
	"io"
	"net/http"
	"sync"
	"time"
)

const (
	// How many bytes of big requests this machine holds at once. Working on one takes about five times its size,
	// so this has to stay under a fifth of the machine's memory, which is 2 GB.
	mostRoom = 192 << 20
	// One person can't take all of it.
	mostRoomEach = mostRequest
	// How many values a big request may hold. Each takes memory of its own, however small it was on the way here.
	mostValues = 500_000
)

// room keeps big requests from filling the memory.
type room struct {
	mu   sync.Mutex
	left int64
	by   map[string]int64
}

func newRoom() *room { return &room{left: mostRoom, by: map[string]int64{}} }

// take sets room aside. Call the function it returns when done; twice does no harm.
func (r *room) take(who string, n int64) (func(), error) {
	if err := r.add(who, n); err != nil {
		return nil, err
	}
	return sync.OnceFunc(func() { r.give(who, n) }), nil
}

func (r *room) add(who string, n int64) error {
	r.mu.Lock()
	defer r.mu.Unlock()
	if r.by[who]+n > mostRoomEach {
		return &apiError{Status: 429, Type: "rate_limit_error", Message: "Too much at once. Give it a moment.", RetryAfter: 5 * time.Second}
	}
	if n > r.left {
		return &apiError{Status: 529, Type: "overloaded_error", Message: "Nines is swamped right now. Try again in a minute.", RetryAfter: 10 * time.Second, cause: errors.New("no memory left for this request")}
	}
	r.left -= n
	r.by[who] += n
	return nil
}

func (r *room) give(who string, n int64) {
	r.mu.Lock()
	defer r.mu.Unlock()
	r.left += n
	if r.by[who] -= n; r.by[who] <= 0 {
		delete(r.by, who)
	}
}

// read takes in a request's body, and room for each part as it arrives. Only saying that it'll be big takes none from anyone.
// Call the function it returns when done with the body.
func (r *room) read(w http.ResponseWriter, req *http.Request, who string, most int64, within time.Duration) ([]byte, func(), error) {
	// What clearly won't fit is told so before it's sent.
	fits, err := r.take(who, min(max(req.ContentLength, 0), most))
	if err != nil {
		return nil, nil, err
	}
	fits()
	rc := http.NewResponseController(w)
	rc.SetReadDeadline(time.Now().Add(within))
	in := &arriving{from: http.MaxBytesReader(w, req.Body, most), room: r, who: who}
	b, err := io.ReadAll(in)
	done := sync.OnceFunc(func() { r.give(who, in.got) })
	if err != nil {
		done()
		return nil, nil, err
	}
	rc.SetReadDeadline(time.Time{})
	return b, done, nil
}

type arriving struct {
	from io.Reader
	room *room
	who  string
	got  int64
}

func (a *arriving) Read(into []byte) (int, error) {
	n, err := a.from.Read(into)
	if full := a.room.add(a.who, int64(n)); full != nil {
		return 0, full
	}
	a.got += int64(n)
	return n, err
}

// tooManyValues counts before anything is parsed: every value but the first follows one of these.
func tooManyValues(b []byte) bool {
	n, inText := 0, false
	for i := 0; i < len(b); i++ {
		switch c := b[i]; {
		case inText && c == '\\':
			i++
		case c == '"':
			inText = !inText
		case !inText && (c == ',' || c == '[' || c == '{'):
			n++
		}
	}
	return n > mostValues
}

// parcel is a request body that can be let go of once it's sent, though the reply may take minutes more.
type parcel struct {
	mu sync.Mutex
	b  []byte
}

func (p *parcel) drop() { p.mu.Lock(); p.b = nil; p.mu.Unlock() }
func (p *parcel) open() (io.ReadCloser, error) {
	return io.NopCloser(&parcelReader{p: p}), nil
}

type parcelReader struct {
	p  *parcel
	at int
}

func (r *parcelReader) Read(into []byte) (int, error) {
	r.p.mu.Lock()
	defer r.p.mu.Unlock()
	if r.at >= len(r.p.b) {
		return 0, io.EOF
	}
	n := copy(into, r.p.b[r.at:])
	r.at += n
	return n, nil
}
