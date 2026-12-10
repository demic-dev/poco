//! Notification history: what the toasts and the palette's ! mode show.

use serde::{Deserialize, Serialize};

/// Oldest entries go first once the history is this long.
const HISTORY_MAX: usize = 200;

#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
#[serde(default)]
pub struct Notification {
    pub id: u32,
    pub app: String,
    /// An icon name or path: the notification's own icon, else its desktop entry.
    pub icon: String,
    pub summary: String,
    pub body: String,
    /// `[key, label]` pairs, in the order the app sent them.
    pub actions: Vec<[String; 2]>,
    /// 0 low, 1 normal, 2 critical.
    pub urgency: u8,
    /// Seconds since the epoch.
    pub time: u64,
    pub unread: bool,
    /// The spec's category hint, as in `im.received`.
    pub category: String,
    /// The app keeps it after an action, so an action doesn't close it.
    pub resident: bool,
    /// Shown but never kept in the history.
    #[serde(skip)]
    pub transient: bool,
}

/// An app, or one conversation in it (`who`, the sender a chat app puts in the summary),
/// whose notifications go to the history without a toast or a sound until `until`.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
#[serde(default)]
pub struct Mute {
    pub app: String,
    /// Empty for the whole app.
    pub who: String,
    /// Seconds since the epoch; 0 until it's unmuted.
    pub until: u64,
}

/// Whether `n` is muted at `now`. Expired mutes don't count.
pub fn is_muted(mutes: &[Mute], app: &str, summary: &str, now: u64) -> bool {
    mutes.iter().any(|m| {
        m.app == app && (m.who.is_empty() || m.who == summary) && (m.until == 0 || m.until > now)
    })
}

/// Whether `minute` (of the day) falls in `from..to`, which may wrap past midnight.
pub fn in_window(minute: u32, from: u32, to: u32) -> bool {
    if from <= to {
        (from..to).contains(&minute)
    } else {
        minute >= from || minute < to
    }
}

/// Whether `n` still toasts during do not disturb, given `notifications.through`. No common
/// app sets the "alarm" category, so "alarms" catches only those that do.
pub fn breaks_dnd(n: &Notification, through: &[String]) -> bool {
    let listed = |name: &str| through.iter().any(|t| t == name);
    (n.urgency == 2 && listed("critical")) || (n.category.contains("alarm") && listed("alarms"))
}

#[derive(Default)]
pub struct Store {
    pub items: Vec<Notification>,
    last_id: u32,
}

impl Store {
    pub fn from_items(items: Vec<Notification>) -> Store {
        let last_id = items.iter().map(|n| n.id).max().unwrap_or(0);
        Store { items, last_id }
    }

    /// Adds `n`, or replaces the entry `replaces` in place. Returns its id.
    pub fn add(&mut self, mut n: Notification, replaces: u32) -> u32 {
        if let Some(old) = self
            .items
            .iter_mut()
            .find(|o| replaces != 0 && o.id == replaces)
        {
            n.id = replaces;
            *old = n;
            return replaces;
        }
        self.last_id += 1;
        n.id = self.last_id;
        if !n.transient {
            self.items.push(n);
            let excess = self.items.len().saturating_sub(HISTORY_MAX);
            self.items.drain(..excess);
        }
        self.last_id
    }

    /// Puts back notifications that were removed, in time order, keeping their ids.
    pub fn restore(&mut self, items: Vec<Notification>) {
        for n in items {
            if self.get(n.id).is_none() {
                self.items.push(n);
            }
        }
        self.items.sort_by_key(|n| n.time);
    }

    pub fn get(&self, id: u32) -> Option<&Notification> {
        self.items.iter().find(|n| n.id == id)
    }

    pub fn mark_read(&mut self, id: u32) -> bool {
        match self.items.iter_mut().find(|n| n.id == id) {
            Some(n) => {
                n.unread = false;
                true
            }
            None => false,
        }
    }

    pub fn remove(&mut self, id: u32) -> bool {
        let before = self.items.len();
        self.items.retain(|n| n.id != id);
        self.items.len() != before
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_muted_conversation_leaves_the_rest_of_the_app_alone() {
        let mutes = [Mute {
            app: "Signal".into(),
            who: "Ana Ruiz".into(),
            until: 100,
        }];
        assert!(is_muted(&mutes, "Signal", "Ana Ruiz", 50));
        assert!(!is_muted(&mutes, "Signal", "Bo", 50));
        assert!(!is_muted(&mutes, "Signal", "Ana Ruiz", 100));
    }

    #[test]
    fn a_mute_without_an_end_lasts() {
        let mutes = [Mute {
            app: "Mail".into(),
            ..Default::default()
        }];
        assert!(is_muted(&mutes, "Mail", "anything", u64::MAX));
    }

    #[test]
    fn window_wraps_past_midnight() {
        let (from, to) = (22 * 60, 7 * 60);
        assert!(in_window(23 * 60, from, to));
        assert!(in_window(6 * 60 + 59, from, to));
        assert!(!in_window(7 * 60, from, to));
        assert!(!in_window(12 * 60, from, to));
        assert!(!in_window(10, 8 * 60, 9 * 60));
    }

    #[test]
    fn critical_breaks_through_only_when_listed() {
        let critical = Notification {
            urgency: 2,
            ..Default::default()
        };
        let alarm = Notification {
            category: "x-alarm.fired".into(),
            ..Default::default()
        };
        let through = vec!["critical".to_string()];
        assert!(breaks_dnd(&critical, &through));
        assert!(!breaks_dnd(&critical, &[]));
        assert!(!breaks_dnd(&alarm, &through));
        assert!(breaks_dnd(&alarm, &["alarms".to_string()]));
    }

    fn n(summary: &str) -> Notification {
        Notification {
            summary: summary.into(),
            unread: true,
            ..Default::default()
        }
    }

    #[test]
    fn ids_keep_counting_after_a_restart() {
        let mut store = Store::from_items(vec![Notification { id: 41, ..n("old") }]);
        assert_eq!(store.add(n("new"), 0), 42);
    }

    #[test]
    fn replacing_keeps_the_id_and_the_place() {
        let mut store = Store::default();
        let first = store.add(n("a"), 0);
        store.add(n("b"), 0);
        assert_eq!(store.add(n("a2"), first), first);
        assert_eq!(store.items[0].summary, "a2");
        assert_eq!(store.items.len(), 2);
    }

    #[test]
    fn transient_ones_get_an_id_but_stay_out_of_the_history() {
        let mut store = Store::default();
        let id = store.add(
            Notification {
                transient: true,
                ..n("t")
            },
            0,
        );
        assert_eq!(id, 1);
        assert!(store.items.is_empty());
    }

    #[test]
    fn history_drops_the_oldest_past_the_limit() {
        let mut store = Store::default();
        for i in 0..HISTORY_MAX + 3 {
            store.add(n(&i.to_string()), 0);
        }
        assert_eq!(store.items.len(), HISTORY_MAX);
        assert_eq!(store.items[0].summary, "3");
    }
}
