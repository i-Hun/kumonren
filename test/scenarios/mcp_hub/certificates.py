"""Certificates for the hub and the gateway from an authority of this run, and
those that they must not take from each other."""

import subprocess


def openssl(*arguments):
    subprocess.run(["openssl", *arguments], check=True,
                   stdout=subprocess.DEVNULL, stderr=subprocess.PIPE)


class Authority:
    def __init__(self, directory, name):
        directory.mkdir()
        self.certificate, self.key = directory / f"{name}.crt", directory / f"{name}.key"
        openssl("req", "-x509", "-newkey", "rsa:2048", "-nodes", "-days", "2",
                "-subj", f"/CN={name}", "-keyout", str(self.key), "-out", str(self.certificate))

    def pair(self, directory, name, trusted, days="2"):
        """The files of one side: a pair for `name`, and the authority it trusts."""
        directory.mkdir()
        at = lambda file: str(directory / file)
        openssl("req", "-newkey", "rsa:2048", "-nodes", "-subj", f"/CN={name}",
                "-keyout", at("tls.key"), "-out", at("request"))
        (directory / "names").write_text(f"subjectAltName=DNS:{name}\n")
        openssl("x509", "-req", "-in", at("request"), "-CA", str(self.certificate),
                "-CAkey", str(self.key), "-CAcreateserial", "-days", days,
                "-extfile", at("names"), "-out", at("tls.crt"))
        (directory / "ca.crt").write_bytes(trusted.certificate.read_bytes())
        for file in ("request", "names"):
            (directory / file).unlink()
        # The files die with this run.
        (directory / "tls.key").chmod(0o644)
        return directory


class Certificates:
    """`hub` and `gateway` fit together. `wrong` has a side, what is wrong with its
    certificate, and the files."""

    def __init__(self, files):
        ours, other = Authority(files / "ours", "ours"), Authority(files / "other", "other")
        self.hub = ours.pair(files / "hub", "hub", ours)
        self.gateway = ours.pair(files / "gateway", "gateway", ours)
        self.wrong = [
            ("hub", "a hub of another authority",
             other.pair(files / "foreign-hub", "hub", ours)),
            ("hub", "a hub with another name",
             ours.pair(files / "renamed-hub", "elsewhere", ours)),
            ("hub", "a hub whose certificate has expired",
             ours.pair(files / "expired-hub", "hub", ours, days="0")),
            ("gateway", "a gateway of another authority",
             other.pair(files / "foreign-gateway", "gateway", ours)),
        ]
