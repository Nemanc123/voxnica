package gateway

import (
	"testing"
	"time"
)

func TestHubDetachKeepsReplacementClient(t *testing.T) {
	hub := NewHub()
	session := &Session{ID: "s1", UserID: "u1"}
	oldClient := newClient(hub, nil, session)
	freshClient := newClient(hub, nil, session)

	hub.Attach(session, oldClient)
	hub.Attach(session, freshClient)

	// Старое соединение закрывается позже нового: оно не должно снять новое.
	if hub.Detach(session, oldClient) {
		t.Fatal("old Detach не должен объявлять offline")
	}
	if !hub.IsAttached(session) {
		t.Fatal("новое соединение должно остаться привязанным")
	}
	if hub.online["u1"] != 1 {
		t.Fatalf("online = %d, ожидали 1", hub.online["u1"])
	}

	if !hub.Detach(session, freshClient) {
		t.Fatal("последний Detach должен объявлять offline")
	}
	if hub.IsAttached(session) {
		t.Fatal("после последнего Detach сессия не привязана")
	}
}

func TestPushAfterCloseDoesNotPanic(t *testing.T) {
	hub := NewHub()
	session := &Session{ID: "s1", UserID: "u1"}
	client := newClient(hub, nil, session)

	client.close()

	defer func() {
		if r := recover(); r != nil {
			t.Fatalf("push после close паникует: %v", r)
		}
	}()
	client.push([]byte("event"))
}

func TestHandlerRevokeSessionsClosesSocket(t *testing.T) {
	hub := NewHub()
	store := NewSessionStore()
	session := store.Create("user-1", "auth-1", []string{"g1"})
	client := newClient(hub, nil, session, store)
	hub.Attach(session, client)

	h := &Handler{hub: hub, sessions: store}
	h.RevokeSessions("user-1", "auth-1")

	if hub.IsAttached(session) {
		t.Fatal("сокет должен быть отвязан")
	}
	if !client.closed.Load() {
		t.Fatal("клиент должен быть закрыт")
	}
	if _, ok := store.Get(session.ID); ok {
		t.Fatal("сессия не должна возобновляться после logout")
	}
	if hub.IsOnline("user-1") {
		t.Fatal("пользователь должен быть offline")
	}
}

func TestHandlerRevokeSessionsLeavesOtherAuthSession(t *testing.T) {
	hub := NewHub()
	store := NewSessionStore()
	session := store.Create("user-1", "auth-1", []string{"g1"})
	client := newClient(hub, nil, session, store)
	hub.Attach(session, client)

	h := &Handler{hub: hub, sessions: store}
	h.RevokeSessions("user-1", "auth-2")

	if !hub.IsAttached(session) {
		t.Fatal("чужой logout не должен отвязывать сокет")
	}
	if client.closed.Load() {
		t.Fatal("чужой logout не должен закрывать клиент")
	}
	if _, ok := store.Get(session.ID); !ok {
		t.Fatal("сессия должна оставаться доступной")
	}
}

func TestSessionStoreSweepDoesNotDelete(t *testing.T) {
	store := NewSessionStore()
	now := time.Now()
	store.Create("user-1", "", nil)

	if got := store.Sweep(now.Add(sessionTTL - time.Second)); len(got) != 0 {
		t.Fatalf("свежая сессия попала в sweep: %d", len(got))
	}
	if got := store.Sweep(now.Add(sessionTTL + time.Second)); len(got) != 1 {
		t.Fatalf("истёкшая сессия не попала в sweep: %d", len(got))
	}
	if store.Len() != 1 {
		t.Fatalf("Sweep не должен удалять, Len = %d", store.Len())
	}
}
