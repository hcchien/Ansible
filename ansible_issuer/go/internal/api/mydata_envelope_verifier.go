package api

import (
	"archive/zip"
	"bytes"
	"context"
	"crypto"
	"crypto/rsa"
	"crypto/sha256"
	"crypto/x509"
	"encoding/base64"
	"encoding/hex"
	"encoding/pem"
	"encoding/xml"
	"errors"
	"fmt"
	"io"
	"path"
	"strings"
	"time"
)

const (
	maxMyDataEvidenceBytes      = 25 << 20
	maxMyDataArchiveEntries     = 32
	maxMyDataExpandedBytes      = 100 << 20
	maxMyDataCompressionRatio   = 100
	maxMyDataManifestBytes      = 1 << 20
	maxMyDataCertificateBytes   = 64 << 10
	maxMyDataSignatureBytes     = 16 << 10
	myDataManifestPath          = "META-INFO/manifest.xml"
	myDataManifestSignaturePath = "META-INFO/manifest.sha256withrsa"
	myDataSignerCertificatePath = "META-INFO/certificate.cer"
)

type MyDataEnvelopeError struct{ Code string }

func (e MyDataEnvelopeError) Error() string { return "mydata envelope: " + e.Code }

type MyDataEnvelopeResult struct {
	CertificateSHA256 string
	DataFileCount     int
}

type MyDataEnvelopeVerifier interface {
	VerifyMyDataEnvelope(context.Context, []byte, string, time.Time) (MyDataEnvelopeResult, error)
}

type CertificateStatusChecker interface {
	CheckCertificateStatus(context.Context, *x509.Certificate, [][]*x509.Certificate, time.Time) error
}

type GovernmentMyDataEnvelopeVerifier struct {
	roots         *x509.CertPool
	statusChecker CertificateStatusChecker
}

func NewGovernmentMyDataEnvelopeVerifier(roots *x509.CertPool, statusChecker CertificateStatusChecker) (*GovernmentMyDataEnvelopeVerifier, error) {
	if roots == nil || statusChecker == nil {
		return nil, errors.New("MyData trust roots and revocation status checker are required")
	}
	return &GovernmentMyDataEnvelopeVerifier{roots: roots, statusChecker: statusChecker}, nil
}

func (v *GovernmentMyDataEnvelopeVerifier) VerifyMyDataEnvelope(ctx context.Context, archive []byte, expectedDigest string, now time.Time) (MyDataEnvelopeResult, error) {
	if len(archive) == 0 || len(archive) > maxMyDataEvidenceBytes {
		return MyDataEnvelopeResult{}, MyDataEnvelopeError{Code: "size"}
	}
	digest := sha256.Sum256(archive)
	if hex.EncodeToString(digest[:]) != expectedDigest {
		return MyDataEnvelopeResult{}, MyDataEnvelopeError{Code: "source_digest"}
	}
	reader, err := zip.NewReader(bytes.NewReader(archive), int64(len(archive)))
	if err != nil || len(reader.File) == 0 || len(reader.File) > maxMyDataArchiveEntries {
		return MyDataEnvelopeResult{}, MyDataEnvelopeError{Code: "archive"}
	}
	files := make(map[string]*zip.File, len(reader.File))
	var expanded uint64
	for _, file := range reader.File {
		name := file.Name
		if !safeMyDataArchivePath(name) || file.Flags&1 != 0 {
			return MyDataEnvelopeResult{}, MyDataEnvelopeError{Code: "archive_path"}
		}
		if _, exists := files[name]; exists {
			return MyDataEnvelopeResult{}, MyDataEnvelopeError{Code: "duplicate_entry"}
		}
		files[name] = file
		if file.FileInfo().IsDir() {
			continue
		}
		expanded += file.UncompressedSize64
		if expanded > maxMyDataExpandedBytes ||
			(file.UncompressedSize64 > 1<<20 &&
				(file.CompressedSize64 == 0 || file.UncompressedSize64 > file.CompressedSize64*maxMyDataCompressionRatio)) {
			return MyDataEnvelopeResult{}, MyDataEnvelopeError{Code: "archive_limit"}
		}
	}
	manifest, err := readBoundedZipEntry(files[myDataManifestPath], maxMyDataManifestBytes)
	if err != nil {
		return MyDataEnvelopeResult{}, MyDataEnvelopeError{Code: "manifest_missing"}
	}
	signature, err := readBoundedZipEntry(files[myDataManifestSignaturePath], maxMyDataSignatureBytes)
	if err != nil {
		return MyDataEnvelopeResult{}, MyDataEnvelopeError{Code: "signature_missing"}
	}
	certificatePEM, err := readBoundedZipEntry(files[myDataSignerCertificatePath], maxMyDataCertificateBytes)
	if err != nil {
		return MyDataEnvelopeResult{}, MyDataEnvelopeError{Code: "certificate_missing"}
	}
	leaf, intermediates, err := parseMyDataCertificates(certificatePEM)
	if err != nil {
		return MyDataEnvelopeResult{}, MyDataEnvelopeError{Code: "certificate"}
	}
	if leaf.IsCA ||
		(leaf.KeyUsage != 0 && leaf.KeyUsage&x509.KeyUsageDigitalSignature == 0) {
		return MyDataEnvelopeResult{}, MyDataEnvelopeError{Code: "certificate_usage"}
	}
	publicKey, ok := leaf.PublicKey.(*rsa.PublicKey)
	if !ok || publicKey.N.BitLen() < 2048 || len(signature) != publicKey.Size() {
		return MyDataEnvelopeResult{}, MyDataEnvelopeError{Code: "signature_algorithm"}
	}
	pool := x509.NewCertPool()
	for _, certificate := range intermediates {
		pool.AddCert(certificate)
	}
	chains, err := leaf.Verify(x509.VerifyOptions{
		Roots: v.roots, Intermediates: pool, CurrentTime: now,
		KeyUsages: []x509.ExtKeyUsage{x509.ExtKeyUsageAny},
	})
	if err != nil {
		return MyDataEnvelopeResult{}, MyDataEnvelopeError{Code: "certificate_trust"}
	}
	if err := v.statusChecker.CheckCertificateStatus(ctx, leaf, chains, now); err != nil {
		return MyDataEnvelopeResult{}, MyDataEnvelopeError{Code: "certificate_status"}
	}
	manifestDigest := sha256.Sum256(manifest)
	if rsa.VerifyPKCS1v15(publicKey, crypto.SHA256, manifestDigest[:], signature) != nil {
		return MyDataEnvelopeResult{}, MyDataEnvelopeError{Code: "manifest_signature"}
	}
	entries, err := parseMyDataManifest(manifest)
	if err != nil {
		return MyDataEnvelopeResult{}, MyDataEnvelopeError{Code: "manifest"}
	}
	dataFiles := make(map[string]*zip.File)
	for name, file := range files {
		if file.FileInfo().IsDir() || strings.HasPrefix(name, "META-INFO/") {
			continue
		}
		dataFiles[name] = file
	}
	if len(dataFiles) == 0 || len(entries) != len(dataFiles) {
		return MyDataEnvelopeResult{}, MyDataEnvelopeError{Code: "manifest_coverage"}
	}
	for name, expected := range entries {
		file := dataFiles[name]
		if file == nil {
			return MyDataEnvelopeResult{}, MyDataEnvelopeError{Code: "manifest_coverage"}
		}
		actual, err := hashZipEntry(file)
		if err != nil || !bytes.Equal(actual, expected) {
			return MyDataEnvelopeResult{}, MyDataEnvelopeError{Code: "data_digest"}
		}
	}
	certificateDigest := sha256.Sum256(leaf.Raw)
	return MyDataEnvelopeResult{
		CertificateSHA256: hex.EncodeToString(certificateDigest[:]),
		DataFileCount:     len(dataFiles),
	}, nil
}

func safeMyDataArchivePath(name string) bool {
	if name == "" || strings.Contains(name, "\\") || strings.Contains(name, ":") || strings.HasPrefix(name, "/") || path.Clean(name) != strings.TrimSuffix(name, "/") {
		return false
	}
	return !strings.HasPrefix(name, "../") && name != ".."
}

func readBoundedZipEntry(file *zip.File, maximum int64) ([]byte, error) {
	if file == nil || file.FileInfo().IsDir() || file.UncompressedSize64 > uint64(maximum) {
		return nil, errors.New("missing or oversized zip entry")
	}
	reader, err := file.Open()
	if err != nil {
		return nil, err
	}
	defer reader.Close()
	value, err := io.ReadAll(io.LimitReader(reader, maximum+1))
	if err != nil || int64(len(value)) > maximum {
		return nil, errors.New("oversized zip entry")
	}
	return value, nil
}

func parseMyDataCertificates(value []byte) (*x509.Certificate, []*x509.Certificate, error) {
	var certificates []*x509.Certificate
	rest := value
	for len(bytes.TrimSpace(rest)) > 0 {
		block, next := pem.Decode(rest)
		if block == nil || block.Type != "CERTIFICATE" {
			return nil, nil, errors.New("certificate must be PEM")
		}
		certificate, err := x509.ParseCertificate(block.Bytes)
		if err != nil {
			return nil, nil, err
		}
		certificates = append(certificates, certificate)
		rest = next
	}
	if len(certificates) == 0 {
		return nil, nil, errors.New("certificate missing")
	}
	return certificates[0], certificates[1:], nil
}

type myDataManifestCandidate struct {
	depth, captureDepth              int
	path, digest, algorithm, capture string
}

func parseMyDataManifest(value []byte) (map[string][]byte, error) {
	decoder := xml.NewDecoder(bytes.NewReader(value))
	decoder.Strict = true
	entries := make(map[string][]byte)
	depth := 0
	var candidate *myDataManifestCandidate
	for {
		token, err := decoder.Token()
		if errors.Is(err, io.EOF) {
			break
		}
		if err != nil {
			return nil, err
		}
		switch typed := token.(type) {
		case xml.Directive:
			return nil, errors.New("XML directives are not allowed")
		case xml.StartElement:
			depth++
			local := normalizedManifestName(typed.Name.Local)
			if candidate == nil && (local == "file" || local == "fileentry" || local == "entry" || local == "resource") {
				candidate = &myDataManifestCandidate{depth: depth}
				for _, attribute := range typed.Attr {
					assignMyDataManifestValue(candidate, normalizedManifestName(attribute.Name.Local), attribute.Value)
				}
			} else if candidate != nil && isManifestValueName(local) {
				candidate.capture = local
				candidate.captureDepth = depth
			}
		case xml.CharData:
			if candidate != nil && candidate.capture != "" {
				switch candidate.capture {
				case "path", "fullpath", "filename", "name", "uri":
					candidate.path += string(typed)
				case "digest", "checksum", "sha256", "hash":
					candidate.digest += string(typed)
				case "algorithm", "checksumtype", "digestmethod":
					candidate.algorithm += string(typed)
				}
			}
		case xml.EndElement:
			if candidate != nil && candidate.captureDepth == depth {
				candidate.capture = ""
				candidate.captureDepth = 0
			}
			if candidate != nil && candidate.depth == depth {
				name := strings.TrimPrefix(strings.TrimSpace(candidate.path), "./")
				algorithm := strings.ToLower(strings.NewReplacer("-", "", "_", "", " ", "").Replace(candidate.algorithm))
				if !safeMyDataArchivePath(name) || strings.HasPrefix(name, "META-INFO/") || (algorithm != "" && algorithm != "sha256") {
					return nil, errors.New("invalid manifest entry")
				}
				digest, err := decodeMyDataDigest(candidate.digest)
				if err != nil || len(digest) != sha256.Size {
					return nil, errors.New("invalid manifest digest")
				}
				if _, exists := entries[name]; exists {
					return nil, errors.New("duplicate manifest entry")
				}
				entries[name] = digest
				candidate = nil
			}
			depth--
		}
		if len(entries) > maxMyDataArchiveEntries {
			return nil, errors.New("manifest entry limit")
		}
	}
	if candidate != nil || len(entries) == 0 {
		return nil, errors.New("manifest entries missing")
	}
	return entries, nil
}

func normalizedManifestName(value string) string {
	return strings.ToLower(strings.NewReplacer("-", "", "_", "").Replace(value))
}

func isManifestValueName(value string) bool {
	switch value {
	case "path", "fullpath", "filename", "name", "uri", "digest", "checksum", "sha256", "hash", "algorithm", "checksumtype", "digestmethod":
		return true
	default:
		return false
	}
}

func assignMyDataManifestValue(candidate *myDataManifestCandidate, name, value string) {
	switch name {
	case "path", "fullpath", "filename", "name", "uri":
		candidate.path = value
	case "digest", "checksum", "sha256", "hash":
		candidate.digest = value
	case "algorithm", "checksumtype", "digestmethod":
		candidate.algorithm = value
	}
}

func decodeMyDataDigest(value string) ([]byte, error) {
	value = strings.TrimSpace(strings.TrimPrefix(strings.TrimSpace(value), "sha256:"))
	if decoded, err := hex.DecodeString(value); err == nil {
		return decoded, nil
	}
	for _, encoding := range []*base64.Encoding{base64.StdEncoding, base64.RawStdEncoding} {
		if decoded, err := encoding.DecodeString(value); err == nil {
			return decoded, nil
		}
	}
	return nil, errors.New("unsupported digest encoding")
}

func hashZipEntry(file *zip.File) ([]byte, error) {
	reader, err := file.Open()
	if err != nil {
		return nil, err
	}
	defer reader.Close()
	digest := sha256.New()
	if _, err := io.Copy(digest, reader); err != nil {
		return nil, err
	}
	return digest.Sum(nil), nil
}

type CRLSetCertificateStatusChecker struct{ lists []*x509.RevocationList }

func NewCRLSetCertificateStatusChecker(values [][]byte) (*CRLSetCertificateStatusChecker, error) {
	checker := &CRLSetCertificateStatusChecker{}
	for _, value := range values {
		rest := value
		for len(bytes.TrimSpace(rest)) > 0 {
			block, next := pem.Decode(rest)
			if block == nil || block.Type != "X509 CRL" {
				return nil, fmt.Errorf("MyData CRL must be PEM encoded")
			}
			list, err := x509.ParseRevocationList(block.Bytes)
			if err != nil {
				return nil, err
			}
			checker.lists = append(checker.lists, list)
			rest = next
		}
	}
	if len(checker.lists) == 0 {
		return nil, errors.New("at least one MyData CRL is required")
	}
	return checker, nil
}

func (c *CRLSetCertificateStatusChecker) CheckCertificateStatus(_ context.Context, leaf *x509.Certificate, chains [][]*x509.Certificate, now time.Time) error {
	for _, chain := range chains {
		if len(chain) < 2 || !bytes.Equal(chain[0].Raw, leaf.Raw) {
			continue
		}
		valid := true
		// The trust anchor is excluded. Every signed certificate below it,
		// including intermediates, must be covered by a fresh CRL.
		for index := 0; index < len(chain)-1; index++ {
			if c.checkCertificate(chain[index], chain[index+1], now) != nil {
				valid = false
				break
			}
		}
		if valid {
			return nil
		}
	}
	return errors.New("no verified chain has complete fresh CRL coverage")
}

func (c *CRLSetCertificateStatusChecker) checkCertificate(certificate, issuer *x509.Certificate, now time.Time) error {
	covered := false
	for _, list := range c.lists {
		if !bytes.Equal(list.RawIssuer, certificate.RawIssuer) {
			continue
		}
		if list.CheckSignatureFrom(issuer) != nil || now.Before(list.ThisUpdate) || list.NextUpdate.IsZero() || !now.Before(list.NextUpdate) {
			continue
		}
		covered = true
		for _, revoked := range list.RevokedCertificateEntries {
			if revoked.SerialNumber.Cmp(certificate.SerialNumber) == 0 {
				return errors.New("MyData signing certificate is revoked")
			}
		}
	}
	if covered {
		return nil
	}
	return errors.New("no fresh CRL covers a MyData certificate")
}

var _ MyDataEnvelopeVerifier = (*GovernmentMyDataEnvelopeVerifier)(nil)
var _ CertificateStatusChecker = (*CRLSetCertificateStatusChecker)(nil)
