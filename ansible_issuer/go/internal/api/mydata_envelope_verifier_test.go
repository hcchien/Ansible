package api

import (
	"archive/zip"
	"bytes"
	"context"
	"crypto"
	"crypto/rand"
	"crypto/rsa"
	"crypto/sha256"
	"crypto/x509"
	"crypto/x509/pkix"
	"encoding/hex"
	"encoding/pem"
	"fmt"
	"math/big"
	"testing"
	"time"
)

type myDataFixture struct {
	now       time.Time
	roots     *x509.CertPool
	crlPEM    []byte
	manifest  []byte
	signature []byte
	certPEM   []byte
	data      []byte
}

func newMyDataFixture(t *testing.T, revoked bool, crlNextUpdate time.Time) myDataFixture {
	t.Helper()
	now := time.Date(2026, 8, 31, 12, 0, 0, 0, time.UTC)
	rootKey, err := rsa.GenerateKey(rand.Reader, 2048)
	if err != nil {
		t.Fatal(err)
	}
	rootTemplate := &x509.Certificate{
		SerialNumber: big.NewInt(1), Subject: pkix.Name{CommonName: "Test Government Root"},
		NotBefore: now.Add(-24 * time.Hour), NotAfter: now.Add(24 * time.Hour),
		IsCA: true, BasicConstraintsValid: true,
		KeyUsage: x509.KeyUsageCertSign | x509.KeyUsageCRLSign,
	}
	rootDER, err := x509.CreateCertificate(rand.Reader, rootTemplate, rootTemplate, &rootKey.PublicKey, rootKey)
	if err != nil {
		t.Fatal(err)
	}
	root, err := x509.ParseCertificate(rootDER)
	if err != nil {
		t.Fatal(err)
	}
	leafKey, err := rsa.GenerateKey(rand.Reader, 2048)
	if err != nil {
		t.Fatal(err)
	}
	leafTemplate := &x509.Certificate{
		SerialNumber: big.NewInt(2), Subject: pkix.Name{CommonName: "MyData DP Signer"},
		NotBefore: now.Add(-time.Hour), NotAfter: now.Add(time.Hour),
		BasicConstraintsValid: true, KeyUsage: x509.KeyUsageDigitalSignature,
	}
	leafDER, err := x509.CreateCertificate(rand.Reader, leafTemplate, root, &leafKey.PublicKey, rootKey)
	if err != nil {
		t.Fatal(err)
	}
	leaf, err := x509.ParseCertificate(leafDER)
	if err != nil {
		t.Fatal(err)
	}
	data := []byte(`{"birth_date":"2000-01-01"}`)
	dataDigest := sha256.Sum256(data)
	manifest := []byte(fmt.Sprintf(`<manifest><file path="data.json" algorithm="SHA-256" digest="%s"/></manifest>`, hex.EncodeToString(dataDigest[:])))
	manifestDigest := sha256.Sum256(manifest)
	signature, err := rsa.SignPKCS1v15(rand.Reader, leafKey, crypto.SHA256, manifestDigest[:])
	if err != nil {
		t.Fatal(err)
	}
	revokedEntries := []x509.RevocationListEntry(nil)
	if revoked {
		revokedEntries = []x509.RevocationListEntry{{SerialNumber: leaf.SerialNumber, RevocationTime: now.Add(-time.Minute)}}
	}
	crlDER, err := x509.CreateRevocationList(rand.Reader, &x509.RevocationList{
		Number: big.NewInt(1), ThisUpdate: now.Add(-time.Hour), NextUpdate: crlNextUpdate,
		RevokedCertificateEntries: revokedEntries,
	}, root, rootKey)
	if err != nil {
		t.Fatal(err)
	}
	roots := x509.NewCertPool()
	roots.AddCert(root)
	return myDataFixture{
		now: now, roots: roots,
		crlPEM:   pem.EncodeToMemory(&pem.Block{Type: "X509 CRL", Bytes: crlDER}),
		manifest: manifest, signature: signature,
		certPEM: pem.EncodeToMemory(&pem.Block{Type: "CERTIFICATE", Bytes: leaf.Raw}),
		data:    data,
	}
}

func buildMyDataArchive(t *testing.T, fixture myDataFixture, data, signature []byte) []byte {
	t.Helper()
	var buffer bytes.Buffer
	writer := zip.NewWriter(&buffer)
	for name, value := range map[string][]byte{
		myDataManifestPath:          fixture.manifest,
		myDataManifestSignaturePath: signature,
		myDataSignerCertificatePath: fixture.certPEM,
		"data.json":                 data,
	} {
		entry, err := writer.Create(name)
		if err != nil {
			t.Fatal(err)
		}
		if _, err := entry.Write(value); err != nil {
			t.Fatal(err)
		}
	}
	if err := writer.Close(); err != nil {
		t.Fatal(err)
	}
	return buffer.Bytes()
}

func verifierForFixture(t *testing.T, fixture myDataFixture) *GovernmentMyDataEnvelopeVerifier {
	t.Helper()
	checker, err := NewCRLSetCertificateStatusChecker([][]byte{fixture.crlPEM})
	if err != nil {
		t.Fatal(err)
	}
	verifier, err := NewGovernmentMyDataEnvelopeVerifier(fixture.roots, checker)
	if err != nil {
		t.Fatal(err)
	}
	return verifier
}

func verifyFixture(t *testing.T, verifier MyDataEnvelopeVerifier, archive []byte, now time.Time) (MyDataEnvelopeResult, error) {
	t.Helper()
	digest := sha256.Sum256(archive)
	return verifier.VerifyMyDataEnvelope(context.Background(), archive, hex.EncodeToString(digest[:]), now)
}

func TestGovernmentMyDataEnvelopeVerifierVerifiesWholeEnvelope(t *testing.T) {
	fixture := newMyDataFixture(t, false, time.Date(2026, 9, 1, 0, 0, 0, 0, time.UTC))
	archive := buildMyDataArchive(t, fixture, fixture.data, fixture.signature)
	result, err := verifyFixture(t, verifierForFixture(t, fixture), archive, fixture.now)
	if err != nil {
		t.Fatal(err)
	}
	if result.DataFileCount != 1 || len(result.CertificateSHA256) != 64 {
		t.Fatalf("unexpected result: %#v", result)
	}
}

func TestGovernmentMyDataEnvelopeVerifierRejectsTamperingAndBadSignature(t *testing.T) {
	fixture := newMyDataFixture(t, false, fixtureFuture())
	verifier := verifierForFixture(t, fixture)
	if _, err := verifyFixture(t, verifier, buildMyDataArchive(t, fixture, []byte("tampered"), fixture.signature), fixture.now); err == nil {
		t.Fatal("expected data digest rejection")
	}
	badSignature := append([]byte(nil), fixture.signature...)
	badSignature[0] ^= 0xff
	if _, err := verifyFixture(t, verifier, buildMyDataArchive(t, fixture, fixture.data, badSignature), fixture.now); err == nil {
		t.Fatal("expected manifest signature rejection")
	}
}

func TestGovernmentMyDataEnvelopeVerifierFailsClosedOnTrustAndCRL(t *testing.T) {
	fixture := newMyDataFixture(t, false, fixtureFuture())
	archive := buildMyDataArchive(t, fixture, fixture.data, fixture.signature)
	checker, err := NewCRLSetCertificateStatusChecker([][]byte{fixture.crlPEM})
	if err != nil {
		t.Fatal(err)
	}
	untrusted, err := NewGovernmentMyDataEnvelopeVerifier(x509.NewCertPool(), checker)
	if err != nil {
		t.Fatal(err)
	}
	if _, err := verifyFixture(t, untrusted, archive, fixture.now); err == nil {
		t.Fatal("expected untrusted chain rejection")
	}

	revoked := newMyDataFixture(t, true, fixtureFuture())
	if _, err := verifyFixture(t, verifierForFixture(t, revoked), buildMyDataArchive(t, revoked, revoked.data, revoked.signature), revoked.now); err == nil {
		t.Fatal("expected revoked certificate rejection")
	}
	stale := newMyDataFixture(t, false, time.Date(2026, 8, 31, 11, 0, 0, 0, time.UTC))
	if _, err := verifyFixture(t, verifierForFixture(t, stale), buildMyDataArchive(t, stale, stale.data, stale.signature), stale.now); err == nil {
		t.Fatal("expected stale CRL rejection")
	}
}

func fixtureFuture() time.Time {
	return time.Date(2026, 9, 1, 0, 0, 0, 0, time.UTC)
}
