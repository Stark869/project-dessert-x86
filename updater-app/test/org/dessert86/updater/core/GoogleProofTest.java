package org.dessert86.updater.core;

import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Paths;

/**
 * GoogleProofTest PROOF KEYFILE: what sysupdate.sh google-proof prints, from GoogleProof (tools/test_google_proof.sh compares the two).
 * Exit 0 and "Google OTA proof OK: ..." then the partition lines, or exit 1 and the reason.
 */
public final class GoogleProofTest {
    public static void main(String[] a) throws Exception {
        try {
            GoogleProof.Key k = GoogleProof.parseKey(new String(Files.readAllBytes(Paths.get(a[1])), StandardCharsets.UTF_8));
            GoogleProof p = GoogleProof.verify(Files.readAllBytes(Paths.get(a[0])), k);
            System.out.println("Google OTA proof OK: max_timestamp " + p.maxTimestamp + ", block size " + p.blockSize);
            for (GoogleProof.Part x : p.parts) System.out.println(x);
        } catch (java.io.IOException e) {
            System.out.println(e.getMessage());
            System.exit(1);
        }
    }
}
