import java.io.InputStream;
import java.io.OutputStream;
import java.nio.file.Path;
import java.security.CodeSigner;
import java.security.MessageDigest;
import java.security.cert.X509Certificate;
import java.util.HashSet;
import java.util.HexFormat;
import java.util.Locale;
import java.util.jar.JarFile;
import java.util.zip.ZipFile;

class VerifyAabSignature {
    private static boolean signingMetadata(String name) {
        return name.equalsIgnoreCase("META-INF/MANIFEST.MF")
                || name.toUpperCase(Locale.ROOT).matches("META-INF/[A-Z0-9_-]+\\.(SF|RSA|DSA|EC)");
    }

    private static void verify(Path archive, String fingerprint) throws Exception {
        if (fingerprint == null || !fingerprint.matches("(?i)[0-9a-f]{64}|(?:[0-9a-f]{2}:){31}[0-9a-f]{2}")) {
            throw new IllegalArgumentException("Invalid approved upload fingerprint configuration");
        }
        byte[] expected = HexFormat.of().parseHex(fingerprint.replace(":", ""));
        try (JarFile jar = new JarFile(archive.toFile(), true, ZipFile.OPEN_READ)) {
            var names = new HashSet<String>();
            var entries = jar.entries();
            int payloadCount = 0;
            int manifestCount = 0;
            String signatureFile = null;
            String signatureBlock = null;
            while (entries.hasMoreElements()) {
                var entry = entries.nextElement();
                String name = entry.getName();
                if (!names.add(name) || name.startsWith("/") || name.contains("\\")
                        || Path.of(name).normalize().startsWith("..")
                        || !Path.of(name).normalize().toString().replace('\\', '/')
                                .equals(entry.isDirectory() ? name.substring(0, name.length() - 1) : name)) {
                    throw new IllegalArgumentException("Duplicate or noncanonical archive entry");
                }
                if (entry.isDirectory()) {
                    if (entry.getSize() != 0) {
                        throw new IllegalArgumentException("Archive directory contains data");
                    }
                    continue;
                }
                if (signingMetadata(name)) {
                    String metadata = name.toUpperCase(Locale.ROOT);
                    if (metadata.equals("META-INF/MANIFEST.MF")) {
                        manifestCount++;
                    } else if (metadata.endsWith(".SF") && signatureFile == null) {
                        signatureFile = metadata.substring(0, metadata.lastIndexOf('.'));
                    } else if (!metadata.endsWith(".SF") && signatureBlock == null) {
                        signatureBlock = metadata.substring(0, metadata.lastIndexOf('.'));
                    } else {
                        throw new IllegalArgumentException("Unexpected additional signing metadata");
                    }
                    continue;
                }
                // JarFile only verifies an entry and exposes its signers after a complete read.
                try (InputStream input = jar.getInputStream(entry)) {
                    input.transferTo(OutputStream.nullOutputStream());
                }
                CodeSigner[] signers = entry.getCodeSigners();
                if (signers == null || signers.length != 1) {
                    throw new IllegalArgumentException("Payload entry does not have exactly one verified signer");
                }
                var leaf = (X509Certificate) signers[0].getSignerCertPath().getCertificates().get(0);
                leaf.checkValidity();
                byte[] actual = MessageDigest.getInstance("SHA-256").digest(leaf.getEncoded());
                if (!MessageDigest.isEqual(expected, actual)) {
                    throw new IllegalArgumentException("Upload certificate does not match approval");
                }
                payloadCount++;
            }
            if (payloadCount == 0 || manifestCount != 1 || signatureFile == null
                    || !signatureFile.equals(signatureBlock)) {
                throw new IllegalArgumentException("Archive is missing a single complete signature or signed payload");
            }
        }
    }

    public static void main(String[] args) {
        try {
            verify(Path.of(args[0]), System.getenv("ANDROID_UPLOAD_CERT_SHA256"));
        } catch (IllegalArgumentException ex) {
            System.err.println("AAB signature gate failed: signature policy rejected the archive or fingerprint.");
            System.exit(1);
        } catch (Exception ex) {
            System.err.println("AAB signature gate failed: " + ex.getClass().getSimpleName());
            System.exit(1);
        }
        System.out.println("Every AAB payload entry is signed by the approved upload certificate.");
    }
}
