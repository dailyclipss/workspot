import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';
import '../models/job_model.dart';
import '../services/app_language.dart';
import '../utils/salary_utils.dart';
import '../widgets/ad_banner.dart';

class SavedJobsScreen extends StatefulWidget {
  final List<JobModel>? savedJobsList;

  const SavedJobsScreen({super.key, this.savedJobsList});

  @override
  State<SavedJobsScreen> createState() => _SavedJobsScreenState();
}

class _SavedJobsScreenState extends State<SavedJobsScreen> {
  late List<JobModel> _savedJobs;

  @override
  void initState() {
    super.initState();
    _savedJobs = widget.savedJobsList ?? [];
  }

  void _removeSavedJob(String id) {
    setState(() {
      _savedJobs.removeWhere((job) => job.id == id);
    });
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Vakansiya sevimlilərdən silindi')),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      bottomNavigationBar: const AdBannerBar(),
      appBar: AppBar(
        title: const Text('Bəyənilən İşlər'),
        elevation: 0,
      ),
      body: _savedJobs.isEmpty
          ? Center(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(CupertinoIcons.star, size: 64, color: Colors.grey.shade400),
                  const SizedBox(height: 16),
                  Text('Hələ ki, bəyənilən iş yoxdur', style: TextStyle(fontSize: 15, color: Colors.grey.shade600)),
                ],
              ),
            )
          : ListView.builder(
              padding: const EdgeInsets.all(16),
              itemCount: _savedJobs.length,
              itemBuilder: (context, index) {
                final job = _savedJobs[index];
                return Card(
                  margin: const EdgeInsets.only(bottom: 12),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                  elevation: 0,
                  child: ListTile(
                    leading: CircleAvatar(
                      backgroundColor: job.isVip ? Colors.amber.shade100 : const Color(0xFF007AFF).withValues(alpha: 0.1),
                      child: Icon(
                        job.isVip ? CupertinoIcons.star_fill : Icons.storefront,
                        color: job.isVip ? Colors.amber.shade900 : const Color(0xFF007AFF),
                      ),
                    ),
                    title: Text(job.title, style: const TextStyle(fontWeight: FontWeight.bold)),
                    subtitle: Text('${job.companyName} • ${formatSalaryDisplay(job.salaryRange, empty: appLang.translate('salary_negotiable'))}'),
                    trailing: IconButton(
                      icon: const Icon(CupertinoIcons.star_fill, color: Colors.amber),
                      onPressed: () => _removeSavedJob(job.id),
                    ),
                  ),
                );
              },
            ),
    );
  }
}