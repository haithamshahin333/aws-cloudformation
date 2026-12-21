"""Write every IAM policy in a template as plain JSON, for IAM Access Analyzer.

Covers role inline policies, role trust policies (written as <name>-trust.json) and customer managed policies.
Intrinsics are flattened to text with sample values (partition aws, region us-east-1,
account 123456789012, Prefix "example", RolePath "/"); other !Ref/!GetAtt become sample ARNs.
Each Fn::If is written twice: once per branch.
Usage: extract_policies.py <template.yaml> <out-dir>
"""
import json
import sys
from pathlib import Path

import cfnlint.decode


SAMPLE = {
    "AWS::Partition": "aws",
    "AWS::Region": "us-east-1",
    "AWS::AccountId": "123456789012",
    "Prefix": "example",
    "RolePath": "/",
}


def sub(text):
    for k, v in SAMPLE.items():
        text = text.replace("${%s}" % k, v)
    return text


def ref(name):
    if name in SAMPLE:
        return SAMPLE[name]
    # Parameters that hold ARNs (DataKmsKeyArn, EbsKmsKeyArn, ...).
    return "arn:aws:kms:us-east-1:123456789012:key/00000000-0000-0000-0000-000000000000"


def flatten(x, branch):
    if isinstance(x, dict):
        if "Fn::If" in x:
            return flatten(x["Fn::If"][1 + branch], branch)
        if "Fn::Sub" in x:
            v = x["Fn::Sub"]
            return sub(v if isinstance(v, str) else v[0])
        if "Ref" in x:
            return None if x["Ref"] == "AWS::NoValue" else ref(x["Ref"])
        if "Fn::GetAtt" in x:
            # Only role ARNs are used in policies (iam:PassRole of a service role).
            return "arn:aws:iam::123456789012:role/%s" % x["Fn::GetAtt"][0]
        return {k: v for k, v in ((k, flatten(v, branch)) for k, v in x.items()) if v is not None}
    if isinstance(x, list):
        return [v for v in (flatten(i, branch) for i in x) if v is not None]
    return x


def documents(name, props, kind):
    """(file stem, policy document) for every policy of one resource, intrinsics already flattened."""
    if kind == "AWS::IAM::Role":
        yield f"{name}-trust", props["AssumeRolePolicyDocument"]
        for pol in props.get("Policies", []):
            yield f"{name}-{pol['PolicyName']}", pol["PolicyDocument"]
    elif kind == "AWS::IAM::ManagedPolicy":
        yield name, props["PolicyDocument"]


def main(template, out_dir):
    tpl, errors = cfnlint.decode.decode(template)
    assert not errors, errors
    out = Path(out_dir)
    for name, res in tpl["Resources"].items():
        branches = [dict(documents(name, flatten(res.get("Properties", {}), b), res["Type"])) for b in (0, 1)]
        for stem, doc in branches[0].items():
            other = branches[1].get(stem)
            if other is None or other == doc:
                (out / f"{stem}.json").write_text(json.dumps(doc, indent=1))
                continue
            # A policy with an !If: one file per branch. Trust policies keep the -trust.json ending,
            # because validate.sh checks those as resource policies.
            for b, d in ((0, doc), (1, other)):
                file = f"{stem[:-6]}-if{b}-trust.json" if stem.endswith("-trust") else f"{stem}-if{b}.json"
                (out / file).write_text(json.dumps(d, indent=1))


if __name__ == "__main__":
    main(*sys.argv[1:])
