//! One pass's readings for the guard, as `lidguard_core::Readings`: the service's view of the machine.

use lidguard_core::{cc_from_deci_kelvin, Lid, LidActions, Power, Readings, Zone};

use crate::{acpi_zones, active_scheme, capabilities, lid_actions, processor, read_batteries, system_power_status};
use crate::{zone_counters, Capabilities, PowerEvents, Wmi};

/// Keeps the WMI connections and the power notification window open between passes.
pub struct Reader {
    wmi: Wmi,
    events: PowerEvents,
    caps: Option<Capabilities>,
}

impl Default for Reader {
    fn default() -> Self {
        Self::new()
    }
}

fn cc(dk: i64) -> Option<i32> {
    (dk > 0 && dk < 10_000).then(|| cc_from_deci_kelvin(dk as u32))
}

impl Reader {
    pub fn new() -> Self {
        let events = PowerEvents::new();
        events.pump(300);
        Reader { wmi: Wmi::new(), events, caps: capabilities() }
    }

    pub fn events(&self) -> &PowerEvents {
        &self.events
    }

    /// Take every reading once. A reading that cannot be taken is `None`, never a guess.
    pub fn read(&mut self) -> Readings {
        self.events.pump(0);
        // temperatures from the live counter, trip points from ACPI (the service runs elevated)
        let trips = acpi_zones(&self.wmi).unwrap_or_default();
        let mut zones: Vec<Zone> = zone_counters(&self.wmi)
            .unwrap_or_default()
            .into_iter()
            .filter_map(|z| {
                let t = trips.iter().find(|a| a.key == z.key);
                Some(
                    Zone::new(&z.key, cc(z.deci_kelvin?)?)
                        .trips(t.and_then(|t| t.passive_dk).and_then(cc), t.and_then(|t| t.critical_dk).and_then(cc)),
                )
            })
            .collect();
        // a zone ACPI reports and the counter does not still counts, with its own (possibly stale) temperature
        for t in &trips {
            if !zones.iter().any(|z| z.name == t.key) {
                if let Some(temp) = t.deci_kelvin.and_then(cc) {
                    zones.push(Zone::new(&t.key, temp).trips(t.passive_dk.and_then(cc), t.critical_dk.and_then(cc)));
                }
            }
        }
        let p = processor(&self.wmi).unwrap_or_default();
        let batteries = read_batteries();
        let status = system_power_status();
        let lid_actions = active_scheme().and_then(|s| match lid_actions(&s) {
            (Ok(ac), Ok(dc)) => Some(LidActions { ac, dc }),
            _ => None,
        });
        Readings {
            zones,
            speed_limit_pct: p.limit_pct.and_then(|v| u32::try_from(v).ok()),
            cpu_busy_pct: p.utility_pct.and_then(|v| u32::try_from(v.min(100)).ok()),
            battery_cc: batteries.iter().find_map(|b| b.temperature_dk).and_then(|d| cc(d as i64)),
            charge_pct: status.as_ref().filter(|s| !s.no_battery).and_then(|s| s.charge_pct),
            power: status.as_ref().and_then(|s| s.on_mains).map(|m| if m { Power::Mains } else { Power::Battery }),
            has_battery: self.caps.as_ref().is_some_and(|c| c.batteries_present) || batteries.iter().any(|b| b.tagged),
            lid: self.events.lid().and_then(|v| match v {
                0 => Some(Lid::Closed),
                1 => Some(Lid::Open),
                _ => None,
            }),
            lid_actions,
        }
    }
}
