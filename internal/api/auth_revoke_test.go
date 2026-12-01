package api

import "testing"

type recordingRevoker struct {
	calls     int
	userID    string
	sessionID string
}

func (r *recordingRevoker) RevokeSessions(userID, sessionID string) {
	r.calls++
	r.userID = userID
	r.sessionID = sessionID
}

func TestRevokeSessionsCallsGateway(t *testing.T) {
	h := NewAuthHandlers(nil)
	revoker := &recordingRevoker{}
	h.SetSessionRevoker(revoker)

	h.revokeSessions("user-1", "session-1")
	if revoker.calls != 1 || revoker.userID != "user-1" || revoker.sessionID != "session-1" {
		t.Fatalf("revoker = %+v", revoker)
	}

	h.revokeSessions("user-1", "")
	if revoker.calls != 2 || revoker.sessionID != "" {
		t.Fatalf("revoker = %+v", revoker)
	}

	// Без получателя и без revoker вызов не паникует.
	h.revokeSessions("", "session-2")
	if revoker.calls != 2 {
		t.Fatalf("пустой userID не должен вызывать revoker: %+v", revoker)
	}
}
