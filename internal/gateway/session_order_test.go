package gateway

import (
	"encoding/json"
	"sync"
	"testing"
)

func TestAppendDispatchKeepsSequenceOrder(t *testing.T) {
	session := NewSessionStore().Create("user-1", "", nil)

	const eventsCount = 100
	var wg sync.WaitGroup
	wg.Add(eventsCount)
	for i := 0; i < eventsCount; i++ {
		go func(i int) {
			defer wg.Done()
			if _, err := session.appendDispatch("X", map[string]int{"i": i}); err != nil {
				t.Errorf("appendDispatch: %v", err)
			}
		}(i)
	}
	wg.Wait()

	events, ok := session.eventsAfter(0)
	if !ok {
		t.Fatal("ожидали весь буфер")
	}
	if len(events) != eventsCount {
		t.Fatalf("событий %d, ожидали %d", len(events), eventsCount)
	}

	for i, payload := range events {
		var env envelope
		if err := json.Unmarshal(payload, &env); err != nil {
			t.Fatalf("кадр %d: %v", i, err)
		}
		if env.S != int64(i+1) {
			t.Fatalf("порядок нарушен: кадр %d имеет s=%d", i, env.S)
		}
	}
}
