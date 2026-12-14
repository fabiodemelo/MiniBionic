//! Version numbers and the process tree used to add up Bionic's memory.
use std::cmp::Ordering;
use std::collections::{BTreeSet, HashMap};
use std::fmt;

/// A dotted version like "1.2.0" (a leading "v" is ignored). Missing parts count as 0.
#[derive(Debug, Clone)]
pub struct AppVersion {
    pub parts: Vec<u64>,
}

impl AppVersion {
    pub fn parse(text: &str) -> Option<Self> {
        let trimmed = text.strip_prefix('v').unwrap_or(text);
        let parts: Option<Vec<u64>> = trimmed.split('.').map(|p| p.parse().ok()).collect();
        parts.filter(|p| !p.is_empty()).map(|parts| Self { parts })
    }

    fn part(&self, index: usize) -> u64 {
        self.parts.get(index).copied().unwrap_or(0)
    }
}

impl PartialEq for AppVersion {
    fn eq(&self, other: &Self) -> bool {
        self.cmp(other) == Ordering::Equal
    }
}
impl Eq for AppVersion {}

impl Ord for AppVersion {
    fn cmp(&self, other: &Self) -> Ordering {
        let len = self.parts.len().max(other.parts.len());
        (0..len)
            .map(|i| self.part(i).cmp(&other.part(i)))
            .find(|o| o.is_ne())
            .unwrap_or(Ordering::Equal)
    }
}
impl PartialOrd for AppVersion {
    fn partial_cmp(&self, other: &Self) -> Option<Ordering> {
        Some(self.cmp(other))
    }
}

impl fmt::Display for AppVersion {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        let text: Vec<String> = self.parts.iter().map(u64::to_string).collect();
        write!(f, "{}", text.join("."))
    }
}

/// The roots plus every process started under them, sorted.
pub fn descendants(roots: &[u32], table: &[(u32, u32)]) -> Vec<u32> {
    let mut children: HashMap<u32, Vec<u32>> = HashMap::new();
    for &(pid, ppid) in table {
        children.entry(ppid).or_default().push(pid);
    }
    let mut found = BTreeSet::new();
    let mut queue: Vec<u32> = roots.to_vec();
    while let Some(pid) = queue.pop() {
        if found.insert(pid) {
            queue.extend(children.get(&pid).into_iter().flatten());
        }
    }
    found.into_iter().collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    fn v(text: &str) -> AppVersion {
        AppVersion::parse(text).unwrap()
    }

    #[test]
    fn compares_versions_by_number_not_text() {
        let cases = [
            ("1.0.0", "1.0.1", true),
            ("1.0.9", "1.0.10", true),
            ("1.2", "1.2.0", false),
            ("v1.1.0", "1.0.9", false),
            ("2.0.0", "v2.1.0", true),
            ("1.0.0", "1.0.0", false),
        ];
        for (current, candidate, newer) in cases {
            assert_eq!(v(candidate) > v(current), newer, "{candidate} > {current}");
        }
    }

    #[test]
    fn missing_parts_count_as_zero() {
        assert_eq!(v("1.2"), v("1.2.0"));
        assert_eq!(v("v1.2.0").to_string(), "1.2.0");
    }

    #[test]
    fn rejects_text_that_isnt_a_version() {
        assert!(AppVersion::parse("latest").is_none());
        assert!(AppVersion::parse("").is_none());
        assert!(AppVersion::parse("1..2").is_none());
    }

    #[test]
    fn collects_every_descendant_of_the_roots() {
        let table = [(1, 0), (10, 1), (11, 10), (12, 11), (20, 1), (21, 20)];
        assert_eq!(descendants(&[10], &table), [10, 11, 12]);
        assert_eq!(descendants(&[10, 20], &table), [10, 11, 12, 20, 21]);
    }

    #[test]
    fn a_root_that_isnt_in_the_table_is_still_counted() {
        assert_eq!(descendants(&[99], &[]), [99]);
    }

    #[test]
    fn a_loop_in_the_table_does_not_hang() {
        assert_eq!(descendants(&[1], &[(1, 2), (2, 1)]), [1, 2]);
    }
}
