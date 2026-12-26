package main

import (
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"crypto/sha256"
	"crypto/tls"
	"crypto/x509"
	"crypto/x509/pkix"
	"encoding/base64"
	"encoding/hex"
	"encoding/pem"
	"errors"
	"io/fs"
	"math/big"
	"os"
	"path/filepath"
	"time"
)

// Identity is what the QR code vouches for: a certificate to recognise this computer by, and a
// token that lets the phone in.
type Identity struct {
	Cert        tls.Certificate
	Fingerprint string
	Token       string
}

func loadIdentity(dir string) (*Identity, error) {
	path := filepath.Join(dir, "identity.pem")
	data, err := os.ReadFile(path)
	if errors.Is(err, fs.ErrNotExist) {
		if data, err = newIdentity(); err != nil {
			return nil, err
		}
		if err = os.MkdirAll(dir, 0o700); err != nil {
			return nil, err
		}
		err = os.WriteFile(path, data, 0o600)
	}
	if err != nil {
		return nil, err
	}
	cert, err := tls.X509KeyPair(data, data)
	if err != nil {
		return nil, err
	}
	var token string
	for block, rest := pem.Decode(data); block != nil; block, rest = pem.Decode(rest) {
		if block.Type == "PURRKEEP TOKEN" {
			token = base64.RawURLEncoding.EncodeToString(block.Bytes)
		}
	}
	if token == "" {
		return nil, errors.New(path + " is damaged; delete it and pair again")
	}
	sum := sha256.Sum256(cert.Certificate[0])
	return &Identity{Cert: cert, Fingerprint: hex.EncodeToString(sum[:]), Token: token}, nil
}

func newIdentity() ([]byte, error) {
	key, err := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	if err != nil {
		return nil, err
	}
	template := &x509.Certificate{
		SerialNumber: big.NewInt(time.Now().UnixNano()),
		Subject:      pkix.Name{CommonName: "PurrKeep helper"},
		DNSNames:     []string{"purrkeep.local"},
		NotBefore:    time.Now().Add(-24 * time.Hour),
		NotAfter:     time.Now().AddDate(20, 0, 0),
		KeyUsage:     x509.KeyUsageDigitalSignature,
		ExtKeyUsage:  []x509.ExtKeyUsage{x509.ExtKeyUsageServerAuth},
	}
	cert, err := x509.CreateCertificate(rand.Reader, template, template, &key.PublicKey, key)
	if err != nil {
		return nil, err
	}
	keyDER, err := x509.MarshalPKCS8PrivateKey(key)
	if err != nil {
		return nil, err
	}
	token := make([]byte, 24)
	rand.Read(token)
	var out []byte
	for _, b := range []*pem.Block{
		{Type: "CERTIFICATE", Bytes: cert}, {Type: "PRIVATE KEY", Bytes: keyDER}, {Type: "PURRKEEP TOKEN", Bytes: token},
	} {
		out = append(out, pem.EncodeToMemory(b)...)
	}
	return out, nil
}
